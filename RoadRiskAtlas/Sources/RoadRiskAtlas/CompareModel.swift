import Foundation
import SwiftUI

// MARK: - Head-to-head figures
//
// Everything the comparison screen shows, computed from the WHO series for one year.
// Kept free of view code so the numbers are tested on their own.

/// Which country holds the larger value, or neither when they are within 5%.
enum CompareSide: Sendable, Equatable {
    case a, b, even
}

struct CountryComparison {
    /// Ratios below this read as "about the same" rather than naming a higher country.
    static let evenThreshold = 1.05

    /// WHO region name in `world_stats.json` -> regional aggregate key.
    static let regionAggregateKeys: [String: String] = [
        "Africa": "AFR",
        "Americas": "AMR",
        "Eastern Mediterranean": "EMR",
        "Europe": "EUR",
        "South-East Asia": "SEAR",
        "Western Pacific": "WPR",
    ]

    let a: Country
    let b: Country
    let world: WorldStats
    let yearIndex: Int

    var years: [Int] { world.years }
    var year: Int { years.indices.contains(yearIndex) ? years[yearIndex] : world.latestYear }
    var firstYear: Int { years.first ?? 2000 }

    static func value(_ series: [Double?], at index: Int) -> Double? {
        series.indices.contains(index) ? series[index] : nil
    }

    // MARK: Single-year values

    func rate(_ c: Country) -> Double? { Self.value(c.rate, at: yearIndex) }
    func deaths(_ c: Country) -> Double? { Self.value(c.deaths, at: yearIndex) }

    var worldRate: Double? {
        world.aggregates["GLOBAL"].flatMap { Self.value($0, at: yearIndex) }
    }

    func regionalRate(_ c: Country) -> Double? {
        guard let key = Self.regionAggregateKeys[c.region], let series = world.aggregates[key] else { return nil }
        return Self.value(series, at: yearIndex)
    }

    /// Fractional change in the rate from the first WHO year to the comparison year.
    func change(_ c: Country) -> Double? {
        guard let first = c.rate.first ?? nil, first > 0, let now = rate(c) else { return nil }
        return (now - first) / first
    }

    /// 1 is the highest death rate among the countries with data that year.
    func rank(_ c: Country) -> Int? {
        guard let own = rate(c) else { return nil }
        return world.countries.reduce(1) { position, other in
            guard other.iso != c.iso, let value = Self.value(other.rate, at: yearIndex), value > own else {
                return position
            }
            return position + 1
        }
    }

    var rankedCount: Int {
        world.countries.reduce(0) { $0 + (Self.value($1.rate, at: yearIndex) == nil ? 0 : 1) }
    }

    // MARK: Head to head

    var rateRatio: (side: CompareSide, ratio: Double)? {
        Self.ratio(rate(a), rate(b))
    }

    /// Larger over smaller, and which side is larger. Nil unless both values are positive.
    static func ratio(_ x: Double?, _ y: Double?) -> (side: CompareSide, ratio: Double)? {
        guard let x, let y, x > 0, y > 0 else { return nil }
        let ratio = max(x, y) / min(x, y)
        guard ratio >= evenThreshold else { return (.even, ratio) }
        return (x > y ? .a : .b, ratio)
    }

    /// A's rate minus B's rate in every year where both are reported.
    var gapSeries: [(year: Int, gap: Double)] {
        years.indices.compactMap { i in
            guard let x = Self.value(a.rate, at: i), let y = Self.value(b.rate, at: i) else { return nil }
            return (years[i], x - y)
        }
    }

    /// How the size of the gap changed from the first shared year to the comparison year.
    /// Negative means the two countries moved closer together.
    var gapChange: Double? {
        let upToYear = gapSeries.filter { $0.year <= year }
        guard let first = upToYear.first, let last = upToYear.last,
              first.year < last.year, abs(first.gap) > 0 else { return nil }
        return (abs(last.gap) - abs(first.gap)) / abs(first.gap)
    }

    /// The series rebased so its first reported year is 100.
    static func indexed(_ series: [Double?]) -> [Double?] {
        guard let base = series.first(where: { $0 != nil }) ?? nil, base > 0 else {
            return series.map { _ in nil }
        }
        return series.map { $0.map { $0 / base * 100 } }
    }

    /// Whether the WHO 95% intervals (latest year) share any values.
    var intervalsOverlap: Bool? {
        guard let aLow = a.low, let aHigh = a.high, let bLow = b.low, let bHigh = b.high else { return nil }
        return aLow <= bHigh && bLow <= aHigh
    }
}

// MARK: - Screen state

extension AppState {
    var comparison: CountryComparison? {
        guard let world, let a = countryByISO[compareA], let b = countryByISO[compareB] else { return nil }
        return CountryComparison(a: a, b: b, world: world, yearIndex: compareYearIndex)
    }

    /// Picking the country already on the other side swaps the two.
    func setCompare(_ iso: String, side: CompareSide) {
        guard countryByISO[iso] != nil else { return }
        switch side {
        case .a:
            if iso == compareB { compareB = compareA }
            compareA = iso
        case .b:
            if iso == compareA { compareA = compareB }
            compareB = iso
        case .even:
            return
        }
    }

    func swapCompared() {
        let previousA = compareA
        compareA = compareB
        compareB = previousA
    }

    /// Opens the comparison with this country first, keeping the other side.
    func compare(with iso: String) {
        setCompare(iso, side: .a)
        tab = .compare
    }
}
