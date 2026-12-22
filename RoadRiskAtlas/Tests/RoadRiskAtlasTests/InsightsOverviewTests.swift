import XCTest
@testable import RoadRiskAtlas

/// The US Insights overview charts the selected headline figure year by year.
final class InsightsOverviewTests: XCTestCase {
    /// Two years of [fatal, serious, minor, uninjured]; 2021 has no crash count.
    private func fixture() throws -> CrashStats {
        let json = """
        {"source": "test", "unit": "people", "years": [2020, 2021], "samplePersons": 10,
         "sampleCrashes": 5, "totalCrashes": 300,
         "crashesByYear": {"2020": 300},
         "yearly": {"2020": [10, 30, 60, 900], "2021": [20, 20, 160, 800]},
         "dims": {}, "heatmap": []}
        """
        return try JSONDecoder().decode(CrashStats.self, from: Data(json.utf8))
    }

    func testSeriesFollowTheYearlyColumns() throws {
        let stats = try fixture()

        XCTAssertEqual(InsightMetric.fatal.points(in: stats),
                       [InsightPoint(year: 2020, value: 10), InsightPoint(year: 2021, value: 20)])
        XCTAssertEqual(InsightMetric.injured.points(in: stats),
                       [InsightPoint(year: 2020, value: 100), InsightPoint(year: 2021, value: 200)])
        XCTAssertEqual(InsightMetric.severeShare.points(in: stats),
                       [InsightPoint(year: 2020, value: 0.4), InsightPoint(year: 2021, value: 0.2)])
    }

    func testYearsWithoutDataAreSkipped() throws {
        let stats = try fixture()

        XCTAssertEqual(InsightMetric.crashes.points(in: stats), [InsightPoint(year: 2020, value: 300)])
    }

    func testHeadlineIsTheTotalOrOverallShare() throws {
        let stats = try fixture()

        XCTAssertEqual(InsightMetric.fatal.headline(stats), Fmt.compact(30))
        XCTAssertEqual(InsightMetric.injured.headline(stats), Fmt.compact(300))
        // (30 fatal + 50 serious) of 300 injured.
        XCTAssertEqual(InsightMetric.severeShare.headline(stats), Fmt.percent(80.0 / 300.0, digits: 1))
    }

    func testRemovedTrendKeysAreGone() {
        for key in ["insights.trendTitle", "insights.trend.fatal", "insights.trend.total", "insights.trend.rate"] {
            XCTAssertNil(Strings.table[key], key)
        }
    }
}
