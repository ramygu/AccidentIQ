import XCTest
@testable import RoadRiskAtlas

/// The comparison screen's numbers: ratio, gap, ranks, rebasing and interval overlap.
final class CountryComparisonTests: XCTestCase {
    private static func country(
        _ iso: String,
        region: String = "Europe",
        rate: [Double?],
        low: Double? = nil,
        high: Double? = nil
    ) -> Country {
        Country(
            iso: iso, iso2: String(iso.prefix(2)), name: iso, region: region, lat: 0, lon: 0,
            rate: rate, deaths: rate.map { $0.map { $0 * 10 } },
            low: low, high: high, male: nil, female: nil, population: nil
        )
    }

    private static func world(_ countries: [Country], years: [Int] = [2000, 2001, 2002]) -> WorldStats {
        WorldStats(
            source: .init(rates: "", population: "", borders: "", note: ""),
            years: years,
            latestYear: years.last ?? 0,
            countries: countries,
            aggregates: ["GLOBAL": [15, 14, 13], "EUR": [9, 8, 7], "EMR": [20, 19, 18]]
        )
    }

    private func comparison(_ a: Country, _ b: Country, others: [Country] = [], at index: Int = 2) -> CountryComparison {
        CountryComparison(a: a, b: b, world: Self.world([a, b] + others), yearIndex: index)
    }

    func testRatioNamesTheHigherSideAndDividesLargerBySmaller() {
        let cmp = comparison(Self.country("AAA", rate: [30, 25, 20]), Self.country("BBB", rate: [10, 8, 5]))

        let ratio = cmp.rateRatio
        XCTAssertEqual(ratio?.side, .a)
        XCTAssertEqual(ratio?.ratio ?? 0, 4, accuracy: 1e-9)
    }

    func testHeroVerdictNamesTheHigherCountryFirst() {
        let saved = AppLanguage.current
        defer { AppLanguage.current = saved }
        AppLanguage.current = .en
        let low = Self.country("LOW", rate: [10, 8, 5])
        let high = Self.country("HIGH", rate: [30, 25, 20])

        XCTAssertEqual(CompareHero.verdict(comparison(low, high)), "The road death rate in HIGH is 4.0 times that of LOW.")
        XCTAssertEqual(CompareHero.verdict(comparison(high, low)), "The road death rate in HIGH is 4.0 times that of LOW.")
        let level = comparison(low, Self.country("EVN", rate: [10, 8, 5.1]))
        XCTAssertEqual(CompareHero.verdict(level), "LOW and EVN have similar road death rates, within 5% of each other.")
        let missing = comparison(low, Self.country("MIS", rate: [nil, nil, nil]))
        XCTAssertEqual(CompareHero.verdict(missing), tr("compare.verdict.noData"))
    }

    func testRatioBelowFivePercentReadsAsEven() {
        let ratio = CountryComparison.ratio(10.4, 10)

        XCTAssertEqual(ratio?.side, .even)
    }

    func testRatioNeedsTwoPositiveRates() {
        XCTAssertNil(CountryComparison.ratio(nil, 4))
        XCTAssertNil(CountryComparison.ratio(0, 4))
    }

    func testGapSkipsYearsMissingOnEitherSide() {
        let cmp = comparison(Self.country("AAA", rate: [12, nil, 9]), Self.country("BBB", rate: [4, 5, nil]))

        XCTAssertEqual(cmp.gapSeries.map(\.year), [2000])
        XCTAssertEqual(cmp.gapSeries.map(\.gap), [8])
    }

    func testGapChangeComparesSizeOfGapFromFirstYearToComparisonYear() {
        let cmp = comparison(Self.country("AAA", rate: [20, 18, 15]), Self.country("BBB", rate: [10, 10, 10]))

        // Gap went from 10 to 5: it narrowed by half.
        XCTAssertEqual(cmp.gapChange ?? 0, -0.5, accuracy: 1e-9)
    }

    func testRankCountsCountriesWithAHigherRateThatYear() {
        let a = Self.country("AAA", rate: [1, 1, 20])
        let b = Self.country("BBB", rate: [1, 1, 5])
        let others = [Self.country("CCC", rate: [1, 1, 30]), Self.country("DDD", rate: [1, 1, nil])]
        let cmp = comparison(a, b, others: others)

        XCTAssertEqual(cmp.rank(a), 2)
        XCTAssertEqual(cmp.rank(b), 3)
        XCTAssertEqual(cmp.rankedCount, 3)
    }

    func testChangeIsMeasuredFromTheFirstYear() {
        let a = Self.country("AAA", rate: [20, 18, 15])
        let cmp = comparison(a, Self.country("BBB", rate: [1, 1, 1]))

        XCTAssertEqual(cmp.change(a) ?? 0, -0.25, accuracy: 1e-9)
    }

    func testIndexedSeriesStartsAtOneHundredFromFirstReportedYear() {
        let indexed = CountryComparison.indexed([nil, 8, 6, nil])

        XCTAssertNil(indexed[0])
        XCTAssertEqual(indexed[1], 100)
        XCTAssertEqual(indexed[2], 75)
        XCTAssertNil(indexed[3])
    }

    func testRegionalRateUsesTheWHORegionAggregate() {
        let a = Self.country("AAA", region: "Eastern Mediterranean", rate: [1, 1, 1])
        let cmp = comparison(a, Self.country("BBB", rate: [1, 1, 1]))

        XCTAssertEqual(cmp.regionalRate(a), 18)
        XCTAssertEqual(cmp.worldRate, 13)
    }

    func testIntervalsOverlapOnlyWhenTheRangesShareValues() {
        let a = Self.country("AAA", rate: [1, 1, 20], low: 15, high: 25)
        let near = Self.country("BBB", rate: [1, 1, 12], low: 9, high: 16)
        let far = Self.country("CCC", rate: [1, 1, 6], low: 4, high: 8)

        XCTAssertEqual(comparison(a, near).intervalsOverlap, true)
        XCTAssertEqual(comparison(a, far).intervalsOverlap, false)
        XCTAssertNil(comparison(a, Self.country("DDD", rate: [1, 1, 1])).intervalsOverlap)
    }

    func testYearIndexOutsideTheSeriesHasNoValue() {
        let cmp = comparison(Self.country("AAA", rate: [1, 2, 3]), Self.country("BBB", rate: [1, 2, 3]), at: 9)

        XCTAssertNil(cmp.rate(cmp.a))
        XCTAssertNil(cmp.rateRatio)
    }
}
