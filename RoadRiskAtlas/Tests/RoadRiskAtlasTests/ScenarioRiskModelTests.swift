import XCTest
@testable import RoadRiskAtlas

@MainActor
final class ScenarioRiskModelTests: XCTestCase {
    private final class Engine: ScenarioBatchServing {
        var isReady = true
        var calls: [[[String: Any]]] = []
        var dropLast = false

        func predictBatch(_ rows: [[String: Any]]) async throws -> [Prediction] {
            calls.append(rows)
            let count = dropLast ? rows.count - 1 : rows.count
            return try (0..<count).map { try Self.prediction(severe: Double($0) / 100) }
        }

        static func prediction(severe: Double) throws -> Prediction {
            let data = Data("""
            {"severity":"Minor","model_scores":{},"calibrated":true,"decision_policy":"test",
             "class_probabilities":{"Uninjured":\(1 - severe),"Minor":0,"Serious":\(severe / 2),"Fatal":\(severe / 2)}}
            """.utf8)
            return try JSONDecoder().decode(Prediction.self, from: data)
        }
    }

    func testScoresEveryScenarioOnceInListOrder() async throws {
        let engine = Engine()
        let risks = ScenarioRiskModel()
        risks.refresh(engine: engine, modelKey: "a")
        risks.refresh(engine: engine, modelKey: "a")
        try await waitUntil { !risks.severe.isEmpty }
        XCTAssertEqual(engine.calls.count, 1)
        let rows = try XCTUnwrap(engine.calls.first)
        XCTAssertEqual(rows.count, PredictorModel.presets.count)
        XCTAssertEqual(rows[0]["hour"] as? Int, PredictorModel.presets[0].hour)
        XCTAssertEqual(Set(rows.map(\.count)), [24])
        XCTAssertEqual(risks.severe[PredictorModel.presets[3].id] ?? -1, 0.03, accuracy: 1e-9)
    }

    func testUnreadyEngineIsSkippedAndANewModelIsScoredAgain() async throws {
        let engine = Engine()
        engine.isReady = false
        let risks = ScenarioRiskModel()
        risks.refresh(engine: engine, modelKey: "a")
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(engine.calls.isEmpty)

        engine.isReady = true
        risks.refresh(engine: engine, modelKey: "a")
        try await waitUntil { engine.calls.count == 1 && !risks.severe.isEmpty }
        risks.refresh(engine: engine, modelKey: "b")
        try await waitUntil { engine.calls.count == 2 }
    }

    func testMismatchedReplyIsAFailureNotAPartialList() async throws {
        let engine = Engine()
        engine.dropLast = true
        let risks = ScenarioRiskModel()
        risks.refresh(engine: engine, modelKey: "a")
        try await waitUntil { risks.failed }
        XCTAssertTrue(risks.severe.isEmpty)

        // The next time the engine is ready, the list is scored again.
        engine.dropLast = false
        risks.refresh(engine: engine, modelKey: "a")
        try await waitUntil { !risks.severe.isEmpty }
        XCTAssertFalse(risks.failed)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), "Timed out waiting for scenario risks")
    }
}
