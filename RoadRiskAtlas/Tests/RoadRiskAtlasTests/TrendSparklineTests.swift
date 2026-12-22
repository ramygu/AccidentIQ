import XCTest
@testable import RoadRiskAtlas

/// The ranking sparklines must follow the timeline and keep each year in its place.
final class TrendSparklineTests: XCTestCase {
    func testScalesValuesToTheirOwnRange() {
        let points = AppState.normalizedTrend([10, 20, 30], through: 2)

        XCTAssertEqual(points.map(\.x), [0, 0.5, 1])
        XCTAssertEqual(points.map(\.y), [0, 0.5, 1])
    }

    func testStopsAtTheTimelineYearButKeepsFullTimelineSpacing() {
        let points = AppState.normalizedTrend([10, 30, 20, 40, 50], through: 2)

        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points.last?.x, 0.5)
        XCTAssertEqual(points.map(\.y), [0, 1, 0.5])
    }

    func testSkipsMissingYearsWithoutShiftingTheOthers() {
        let points = AppState.normalizedTrend([10, nil, 30], through: 2)

        XCTAssertEqual(points.map(\.x), [0, 1])
    }

    func testFlatSeriesSitsInTheMiddle() {
        let points = AppState.normalizedTrend([7, 7, 7], through: 2)

        XCTAssertEqual(points.map(\.y), [0.5, 0.5, 0.5])
    }

    func testReturnsNothingWhenThereIsNoLineToDraw() {
        XCTAssertTrue(AppState.normalizedTrend([5, 6, 7], through: 0).isEmpty)
        XCTAssertTrue(AppState.normalizedTrend([nil, 6, nil], through: 2).isEmpty)
        XCTAssertTrue(AppState.normalizedTrend([], through: 3).isEmpty)
    }

    func testIndexPastTheEndUsesTheWholeSeries() {
        let points = AppState.normalizedTrend([1, 2], through: 9)

        XCTAssertEqual(points.map(\.x), [0, 1])
    }
}
