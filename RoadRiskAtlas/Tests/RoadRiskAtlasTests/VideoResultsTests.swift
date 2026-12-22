import XCTest
@testable import RoadRiskAtlas

/// What the video screen shows under the clip: stored findings, "What if?", lessons and scores.
@MainActor
final class VideoResultsTests: XCTestCase {
    private final class Engine: VideoPredictionServing {
        var isReady = true
        var fails = false
        var batches: [[[String: Any]]] = []

        func predict(_ inputs: [String: Any]) async throws -> Prediction { try Self.prediction(severe: 0.2) }
        func profile(_ inputs: [String: Any], vary: String) async throws -> [ProfilePoint] { [] }
        func predictBatch(_ rows: [[String: Any]]) async throws -> [Prediction] {
            batches.append(rows)
            if fails { throw URLError(.cannotConnectToHost) }
            return try rows.indices.map { try Self.prediction(severe: Double($0 + 1) / 100) }
        }

        static func prediction(severe: Double) throws -> Prediction {
            let data = Data("""
            {"severity":"Minor","model_scores":{},"calibrated":true,"decision_policy":"test",
             "class_probabilities":{"Uninjured":\(1 - severe),"Minor":0,"Serious":\(severe / 2),"Fatal":\(severe / 2)}}
            """.utf8)
            return try JSONDecoder().decode(Prediction.self, from: data)
        }
    }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done(), "timed out")
    }

    // MARK: Stored findings

    func testEveryBundledClipOpensFromStoredFindings() throws {
        let store = VideoFindingsStore.load()
        for example in VideoExample.all {
            let found = try XCTUnwrap(store.findings(for: example), "\(example.id): run --bake-findings")
            XCTAssertNotNil(found.impactTime, example.id)
            XCTAssertEqual(found.duration, example.seconds, accuracy: 0.6, example.id)
            if let reviewed = example.reviewedImpact {
                XCTAssertEqual(try XCTUnwrap(found.impactTime), reviewed, accuracy: 0.1, example.id)
            }
        }
    }

    func testFindingsOfAReplacedClipAreIgnored() throws {
        let example = try XCTUnwrap(VideoExample.all.first)
        var store = VideoFindingsStore.load()
        let entry = try XCTUnwrap(store.clips[example.file])
        store.clips[example.file] = .init(bytes: entry.bytes + 1, findings: entry.findings)
        XCTAssertNil(store.findings(for: example))
        XCTAssertTrue(VideoFindingsStore.load(from: URL(fileURLWithPath: "/nonexistent")).clips.isEmpty)
    }

    // MARK: What if

    private func inputs(_ id: String) throws -> VideoModel.Inputs {
        let example = try XCTUnwrap(VideoExample.all.first { $0.id == id })
        return VideoModel.resolve(findings: VideoFindingsStore.load().findings(for: example), example: example)
    }

    func testWhatIfOffersOnlyChangesThatFitTheCrash() throws {
        let car = try inputs("rearEndTruck")
        let carIDs = WhatIf.candidates(values: car.values, numbers: car.numbers).map(\.id)
        XCTAssertEqual(carIDs.first, "noBelt")
        XCTAssertTrue(carIDs.contains("withCar"), "it hit a truck, so the other party becomes a car")
        XCTAssertFalse(carIDs.contains("withTruck"))

        let walker = try inputs("nightPedestrian")
        let walkerIDs = WhatIf.candidates(values: walker.values, numbers: walker.numbers).map(\.id)
        XCTAssertTrue(walkerIDs.contains("daylight"), "it was night, so the change is daylight")
        XCTAssertTrue(Set(walkerIDs).isDisjoint(with: ["noBelt", "belt", "helmet", "noHelmet", "rollover"]))
    }

    func testWhatIfEditsOnlyTheNamedInputs() throws {
        let base = try inputs("rearEndTruck")
        let change = try XCTUnwrap(WhatIf.candidates(values: base.values, numbers: base.numbers).first { $0.id == "speedLimit" })
        let before = base.payload
        let after = base.payload(changing: change.changes)
        XCTAssertEqual(after["speed_limit"] as? Int, change.speed)
        XCTAssertEqual(before.count, after.count)
        for key in before.keys where key != "speed_limit" {
            XCTAssertEqual("\(before[key]!)", "\(after[key]!)", key)
        }
    }

    func testWhatIfDropsChangesTooSmallToMatter() {
        func result(_ id: String, _ severe: Double) -> WhatIfResult {
            WhatIfResult(change: WhatIf(id: id, icon: "car", changes: [:]), severe: severe)
        }
        let all = [result("a", 0.205), result("b", 0.30), result("c", 0.10), result("d", 0.5), result("e", 0.6), result("f", 0.7)]
        XCTAssertEqual(WhatIf.telling(all, now: 0.20).map(\.id), ["b", "c", "d", "e"])
    }

    func testEveryWhatIfAndLessonHasItsWords() {
        let saved = AppLanguage.current
        defer { AppLanguage.current = saved }
        for language in [AppLanguage.ar, .en] {
            AppLanguage.current = language
            for id in ["noBelt", "belt", "noHelmet", "helmet", "speedLimit", "daylight", "darkRoad", "withCar", "withTruck", "rollover", "older"] {
                XCTAssertNotEqual(tr("video.whatif.\(id)"), "video.whatif.\(id)")
            }
            for lesson in CrashLesson.allCases {
                XCTAssertEqual(lesson.tips.count, 3)
                for tip in lesson.tips {
                    XCTAssertNotEqual(tr("lesson.\(tip.key)"), "lesson.\(tip.key)")
                    XCTAssertTrue(tr("lesson.\(tip.key).detail").hasSuffix("."), tip.key)
                }
            }
        }
    }

    // MARK: Details, lessons, stopping distance

    func testGuessesStayHiddenButTheMainValuesAlwaysShow() {
        let guess = InputOrigin.video(confidence: 0.45, evidence: "x")
        let reading = InputOrigin.video(confidence: 0.8, evidence: "x")
        XCTAssertFalse(VideoReadings.isShown("weather", origin: guess, roadUser: "car"))
        XCTAssertTrue(VideoReadings.isShown("weather", origin: reading, roadUser: "car"))
        XCTAssertFalse(VideoReadings.isShown("surface", origin: .assumed, roadUser: "car"))
        XCTAssertTrue(VideoReadings.isShown("protection", origin: .assumed, roadUser: "car"))
        XCTAssertFalse(VideoReadings.isShown("protection", origin: .assumed, roadUser: "pedestrian"), "nobody on foot wears a belt")
    }

    func testLessonsFollowTheKindOfCrash() {
        XCTAssertEqual(CrashLesson(values: ["road_user": "pedestrian", "collision_type": "pedestrian_cyclist"]), .pedestrian)
        XCTAssertEqual(CrashLesson(values: ["road_user": "motorcycle", "collision_type": "angle"]), .motorcycle)
        XCTAssertEqual(CrashLesson(values: ["road_user": "car", "collision_type": "rear_end"]), .rearEnd)
        XCTAssertEqual(CrashLesson(values: ["road_user": "car", "collision_type": "sideswipe"]), .laneChange)
        XCTAssertEqual(CrashLesson(values: ["road_user": "car", "collision_type": "angle", "rollover": "yes"]), .rollover)
        XCTAssertEqual(CrashLesson(values: ["road_user": "car", "collision_type": "fixed_object"]), .single)
    }

    func testStoppingDistanceAddsUp() {
        let d = StoppingDistance(kmh: 114)
        XCTAssertEqual(d.mph, 71)
        XCTAssertEqual(d.reaction, 48, "31.7 m/s for 1.5 s")
        XCTAssertEqual(d.braking, 72, "v² / 2a at 7 m/s²")
        XCTAssertEqual(d.total, d.reaction + d.braking)
    }

    func testNamedHighwayOverridesTheGuessedLimit() throws {
        let clip = try XCTUnwrap(VideoExample.all.first { $0.id == "looseWheel" })
        let findings = try XCTUnwrap(VideoFindingsStore.load().findings(for: clip))
        XCTAssertEqual(VideoModel.resolve(findings: findings, example: clip).numbers["speed_limit"], 65)
        XCTAssertEqual(VideoModel.resolve(findings: findings, example: clip, overrides: ["speed_limit": "45"])
            .numbers["speed_limit"], 45, "the user's value wins")
    }

    func testSnowLengthensTheStop() {
        XCTAssertEqual(StoppingDistance.Road(surface: "snow_ice"), .snow)
        XCTAssertEqual(StoppingDistance.Road(surface: nil), .dry)
        let dry = StoppingDistance(kmh: 82), snow = StoppingDistance(kmh: 82, road: .snow)
        XCTAssertEqual(snow.reaction, dry.reaction, "the driver reacts as fast on any road")
        XCTAssertEqual(snow.braking, 104, "v² / 2a at 2.5 m/s²")
        XCTAssertGreaterThan(snow.total, dry.total)
    }

    func testCorrectedImpactDiscardsTheStoredFindings() throws {
        let clip = try XCTUnwrap(VideoExample.all.first { $0.reviewedImpact != nil })
        let store = VideoFindingsStore.load()
        XCTAssertNotNil(store.findings(for: clip))
        var corrected = clip
        corrected.reviewedImpact = 0.5
        XCTAssertNil(store.findings(for: corrected))
    }

    // MARK: Scores

    func testLibraryScoresEveryClipInOneRequestPerModel() async throws {
        let engine = Engine()
        let model = VideoModel()
        model.scoreLibrary(engine: engine, modelKey: "a")
        try await wait { !model.scores.isEmpty }
        XCTAssertEqual(engine.batches.count, 1)
        XCTAssertEqual(engine.batches.first?.count, VideoExample.all.count)
        XCTAssertEqual(Set(model.scores.keys), Set(VideoExample.all.map(\.id)))

        model.scoreLibrary(engine: engine, modelKey: "a")
        XCTAssertEqual(engine.batches.count, 1, "the same model is not asked twice")
    }

    func testLibraryRetriesAfterAFailure() async throws {
        let engine = Engine()
        engine.fails = true
        let model = VideoModel()
        model.scoreLibrary(engine: engine, modelKey: "a")
        try await wait { engine.batches.count == 1 }
        try await Task.sleep(nanoseconds: 50_000_000)
        engine.fails = false
        model.scoreLibrary(engine: engine, modelKey: "a")
        try await wait { !model.scores.isEmpty }
    }

    func testCorrectionsDoNotChangeTheLibraryFigure() async throws {
        let engine = Engine()
        let model = VideoModel()
        let example = try XCTUnwrap(VideoExample.all.first)
        model.open(example)
        XCTAssertEqual(model.phase, .done, "stored findings open the clip at once")
        model.schedule(engine: engine)
        try await wait { model.result != nil }
        let figure = model.scores[example.id]
        XCTAssertNotNil(figure)
        XCTAssertFalse(model.whatIfs.isEmpty)

        model.set("age_group", to: "75_plus")
        XCTAssertTrue(model.hasOverrides)
        model.schedule(engine: engine)
        try await wait { !model.busy }
        XCTAssertEqual(model.scores[example.id], figure)
        model.clearOverrides()
        XCTAssertFalse(model.hasOverrides)
    }
}
