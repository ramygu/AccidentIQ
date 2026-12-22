import XCTest
import AppKit
@testable import RoadRiskAtlas

@MainActor
final class PredictorModelTests: XCTestCase {
    private final class Engine: PredictionServing {
        var isReady = true
        var predictions: [Int: CheckedContinuation<Prediction, Error>] = [:]
        var profiles: [Int: CheckedContinuation<[ProfilePoint], Error>] = [:]
        var calls = 0

        func predict(_ inputs: [String: Any]) async throws -> Prediction {
            calls += 1
            let hour = inputs["hour"] as! Int
            return try await withCheckedThrowingContinuation { predictions[hour] = $0 }
        }

        func profile(_ inputs: [String: Any], vary: String) async throws -> [ProfilePoint] {
            let hour = inputs["hour"] as! Int
            return try await withCheckedThrowingContinuation { profiles[hour] = $0 }
        }

        func finish(hour: Int, severity: String) throws {
            // Deliberately complete even after cancellation, like a response already
            // delivered by a transport, to exercise stale-result ownership.
            let data = Data("""
            {"severity":"\(severity)","model_scores":{},"calibrated":false,"decision_policy":"test"}
            """.utf8)
            predictions.removeValue(forKey: hour)?.resume(returning: try JSONDecoder().decode(Prediction.self, from: data))
            profiles.removeValue(forKey: hour)?.resume(returning: [])
        }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), "Timed out waiting for prediction state")
    }

    func testSupersededResultCannotClearNewRequestsBusyState() async throws {
        let engine = Engine()
        let model = PredictorModel()
        model.hour = 8
        model.schedule(engine: engine)
        try await waitUntil { engine.predictions[8] != nil && engine.profiles[8] != nil }

        model.hour = 9
        model.schedule(engine: engine)
        try await waitUntil { engine.predictions[9] != nil && engine.profiles[9] != nil }
        try engine.finish(hour: 8, severity: "Fatal")
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(model.busy)
        XCTAssertNil(model.result)

        try engine.finish(hour: 9, severity: "Minor")
        try await waitUntil { !model.busy }
        XCTAssertEqual(model.result?.severity, "Minor")
        XCTAssertTrue(model.hasRun)
    }

    func testDebounceAndDuplicateScheduleSendOnlyLatestInputs() async throws {
        let engine = Engine()
        let model = PredictorModel()
        model.hour = 8
        model.schedule(engine: engine)
        model.hour = 9
        model.schedule(engine: engine)
        model.schedule(engine: engine)
        try await waitUntil { engine.predictions[9] != nil && engine.profiles[9] != nil }
        XCTAssertEqual(engine.calls, 1)
        XCTAssertNil(engine.predictions[8])
        try engine.finish(hour: 9, severity: "Serious")
        try await waitUntil { !model.busy }
        XCTAssertEqual(model.result?.severity, "Serious")
    }

    func testEngineStopInvalidatesOutstandingResult() async throws {
        let engine = Engine()
        let model = PredictorModel()
        model.hour = 8
        model.schedule(engine: engine)
        try await waitUntil { engine.predictions[8] != nil && engine.profiles[8] != nil }
        engine.isReady = false
        model.schedule(engine: engine)
        try engine.finish(hour: 8, severity: "Fatal")
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.result)
        XCTAssertFalse(model.hasRun)
    }

    func testInputsCoverAllTwentyFourCRSSFeatures() throws {
        let model = PredictorModel()
        let payload = model.inputs()
        XCTAssertEqual(payload.count, 24)
        XCTAssertEqual(Set(payload.keys), Set(FeatureLabels.order))
        XCTAssertEqual(payload["speed_limit"] as? Int, 35)
        XCTAssertEqual(payload["hour"] as? Int, 17)
        XCTAssertEqual(payload["vehicle_age"] as? Int, 8)
        XCTAssertEqual(payload["road_user"] as? String, "car")
        XCTAssertNil(payload["local_authority_ons_district"])
        XCTAssertNil(payload["latitude"])
    }

    func testScenarioListOpensOnTheDefaultScenario() throws {
        let model = PredictorModel()
        let first = try XCTUnwrap(PredictorModel.presets.first)
        XCTAssertEqual(first.values, [:])
        XCTAssertEqual(model.activePreset?.id, first.id)

        model.apply(try XCTUnwrap(PredictorModel.presets.last))
        XCTAssertNotEqual(model.activePreset?.id, first.id)
        model.reset()
        XCTAssertEqual(model.activePreset?.id, first.id)
    }

    func testScenarioCatalogIsLargeGroupedAndUnambiguous() {
        XCTAssertGreaterThanOrEqual(PredictorModel.presets.count, 30)
        for group in PredictorModel.PresetGroup.allCases {
            XCTAssertGreaterThanOrEqual(PredictorModel.presets(in: group).count, 4, group.rawValue)
        }
        // Two scenarios with the same inputs would both light up as selected.
        let keys = PredictorModel.presets.map { p in
            PredictorModel.resolvedValues(p).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
                .joined(separator: "|") + "|\(p.speed)|\(p.hour)|\(p.vehicleAge)"
        }
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func testScenariosUseOnlyKnownCodesIconsAndLabels() {
        let saved = AppLanguage.current
        defer { AppLanguage.current = saved }
        for preset in PredictorModel.presets {
            XCTAssertNotNil(NSImage(systemSymbolName: preset.icon, accessibilityDescription: nil), preset.id)
            XCTAssertTrue((0...23).contains(preset.hour), preset.id)
            XCTAssertTrue((5...80).contains(preset.speed), preset.id)
            for (feature, code) in preset.values {
                XCTAssertTrue(PredictorModel.defaults.keys.contains(feature), "\(preset.id): \(feature)")
                XCTAssertNotEqual(tr("opt.\(feature).\(code)"), "opt.\(feature).\(code)", "\(preset.id): \(code)")
            }
            for language in AppLanguage.allCases {
                AppLanguage.current = language
                XCTAssertNotEqual(preset.title, "preset." + preset.id)
                XCTAssertNotEqual(preset.group.title, "presetGroup." + preset.group.rawValue)
            }
        }
    }

    func testListRowsHaveGroupIconsAndShortRoadUserNames() {
        let saved = AppLanguage.current
        defer { AppLanguage.current = saved }
        for group in PredictorModel.PresetGroup.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: group.icon, accessibilityDescription: nil), group.rawValue)
        }
        let users = Set(PredictorModel.presets.compactMap { PredictorModel.resolvedValues($0)["road_user"] })
        for language in AppLanguage.allCases {
            AppLanguage.current = language
            for user in users {
                XCTAssertNotEqual(tr("scenario.user." + user), "scenario.user." + user, user)
            }
        }
        let suv = PredictorModel.presets.first { PredictorModel.resolvedValues($0)["road_user"] == "suv" }!
        AppLanguage.current = .ar
        XCTAssertTrue(ScenarioLibrary.detail(suv).hasPrefix("\u{200F}SUV"))  // Arabic reading order
        AppLanguage.current = .en
        XCTAssertTrue(ScenarioLibrary.detail(suv).hasPrefix("SUV · "))
        XCTAssertEqual(RiskMeter.figure(0.2), "20%")
        XCTAssertEqual(RiskMeter.figure(0.005), "0.5%")
    }

    func testBriefDescribesTheScenarioWithoutEmptyFacts() throws {
        let pedestrian = try XCTUnwrap(PredictorModel.presets.first { $0.id == "nightPedestrian" })
        let facts = ScenarioBrief.facts(values: PredictorModel.resolvedValues(pedestrian),
                                        speed: pedestrian.speed, hour: pedestrian.hour)
        let ids = facts.map(\.id)
        XCTAssertFalse(ids.contains("protection"))  // "not applicable" says nothing
        XCTAssertTrue(ids.contains("weather"))      // rain
        XCTAssertEqual(facts.first { $0.id == "hour" }?.text, "19:00")
        XCTAssertEqual(Set(ids).count, ids.count)

        let rollover = try XCTUnwrap(PredictorModel.presets.first { $0.id == "unbeltedRollover" })
        let rolloverIDs = ScenarioBrief.facts(values: PredictorModel.resolvedValues(rollover),
                                              speed: rollover.speed, hour: rollover.hour).map(\.id)
        XCTAssertTrue(rolloverIDs.contains("ejection"))
        XCTAssertFalse(rolloverIDs.contains("weather"))
    }

    func testAllowedOptionsFollowTheRoadUser() {
        XCTAssertEqual(PredictorModel.allowed("protection", roadUser: "cyclist"), ["not_applicable"])
        XCTAssertEqual(PredictorModel.allowed("protection", roadUser: "motorcycle"), ["helmet", "no_helmet"])
        XCTAssertEqual(PredictorModel.allowed("airbag", roadUser: "car"), ["deployed", "not_deployed"])
        XCTAssertNil(PredictorModel.allowed("weather", roadUser: "car"))
    }

    func testPresetsAreCompleteCoherentScenarios() throws {
        XCTAssertEqual(Set(PredictorModel.presets.map(\.id)).count, PredictorModel.presets.count)
        for preset in PredictorModel.presets {
            let model = PredictorModel()
            model.apply(preset)
            XCTAssertTrue(model.isPresetActive(preset), preset.id)
            XCTAssertEqual(model.inputs().count, 24, preset.id)
            let user = try XCTUnwrap(model.values["road_user"])
            for feature in ["person_role", "protection", "airbag", "ejection"] {
                if let allowed = PredictorModel.allowed(feature, roadUser: user) {
                    XCTAssertTrue(allowed.contains(model.values[feature] ?? ""), "\(preset.id): \(feature)")
                }
            }
            XCTAssertNotEqual(tr("preset." + preset.id), "preset." + preset.id, "missing label for \(preset.id)")
        }
        let model = PredictorModel()
        let preset = try XCTUnwrap(PredictorModel.presets.first)
        model.apply(preset)
        model.speed += 10
        XCTAssertFalse(model.isPresetActive(preset))
    }

    func testEveryFeatureAndOptionHasLabelsInBothLanguages() {
        let saved = AppLanguage.current
        defer { AppLanguage.current = saved }
        for language in AppLanguage.allCases {
            AppLanguage.current = language
            for feature in FeatureLabels.order {
                XCTAssertNotEqual(FeatureLabels.title(feature), "feature." + feature)
            }
            for (feature, code) in [("road_user", "pedestrian"), ("collision_type", "head_on"),
                                    ("protection", "no_helmet"), ("region", "midwest"), ("age_group", "75_plus")] {
                XCTAssertNotEqual(FeatureLabels.option(feature, code: code), code)
            }
        }
    }

    func testResultBecomesStaleWhenInputsChangeAndFreshAfterRefresh() async throws {
        let engine = Engine()
        let model = PredictorModel()
        model.hour = 8
        XCTAssertTrue(model.isStale)
        model.schedule(engine: engine)
        try await waitUntil { engine.predictions[8] != nil && engine.profiles[8] != nil }
        try engine.finish(hour: 8, severity: "Minor")
        try await waitUntil { !model.busy }
        XCTAssertFalse(model.isStale)

        // A preset applied while the screen is hidden must be detectable on return.
        model.apply(try XCTUnwrap(PredictorModel.presets.first))
        XCTAssertTrue(model.isStale)
        model.reset()
        XCTAssertEqual(model.activePreset?.id, PredictorModel.presets.first?.id)
    }
}
