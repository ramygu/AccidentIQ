import XCTest
@testable import RoadRiskAtlas

final class VideoOverlayParsingTests: XCTestCase {
    func testReadsDashcamTimestampsInSeveralFormats() throws {
        let plain = try XCTUnwrap(VideoAnalyzer.parseTimestamp("2024-09-14 17:00:28  114km/h"))
        XCTAssertEqual(plain.hour, 17)
        XCTAssertEqual(plain.weekday, 7, "14 Sep 2024 was a Saturday; CRSS counts Sunday as 1")

        let slashes = try XCTUnwrap(VideoAnalyzer.parseTimestamp("2024/10/04 08:00"))
        XCTAssertEqual(slashes.hour, 8)
        XCTAssertEqual(slashes.weekday, 6, "4 Oct 2024 was a Friday")

        let dashes = try XCTUnwrap(VideoAnalyzer.parseTimestamp("2025-01-23-08-36.13"))
        XCTAssertEqual(dashes.hour, 8)
        XCTAssertEqual(dashes.minute, 36)
    }

    func testReadsPoliceCameraClocksWithAmPm() throws {
        let night = try XCTUnwrap(VideoAnalyzer.parseTimestamp("2024-04-28 12:48:53 AM"))
        XCTAssertEqual(night.hour, 0, "12 a.m. is midnight")
        XCTAssertEqual(night.weekday, 1, "28 Apr 2024 was a Sunday")

        let monthFirst = try XCTUnwrap(VideoAnalyzer.parseTimestamp("07-03-2024 Wed 04:38:00 PM"))
        XCTAssertEqual(monthFirst.month, 7)
        XCTAssertEqual(monthFirst.day, 3)
        XCTAssertEqual(monthFirst.hour, 16)
        XCTAssertEqual(monthFirst.weekday, 4, "3 Jul 2024 was a Wednesday")

        let spaced = try XCTUnwrap(VideoAnalyzer.parseTimestamp("04/ 16/ 2024 07:02:14 PM"))
        XCTAssertEqual(spaced.hour, 19)
        XCTAssertEqual(VideoAnalyzer.parseTimestamp("2024-04-28 12:00 PM")?.hour, 12, "12 p.m. is noon")
    }

    func testRejectsTextThatIsNotADate() {
        XCTAssertNil(VideoAnalyzer.parseTimestamp("LC0DH4CD8R6051746"))
        XCTAssertNil(VideoAnalyzer.parseTimestamp("2024-13-40 25:61"))
        XCTAssertNil(VideoAnalyzer.parseTimestamp("2024-04-28 13:10 PM"), "13 is not a 12-hour clock hour")
    }

    func testReadsOnScreenSpeedInKilometresPerHour() {
        XCTAssertEqual(VideoAnalyzer.parseSpeed("114km/h"), 114)
        XCTAssertEqual(VideoAnalyzer.parseSpeed("62 MPH"), 100)
        XCTAssertEqual(VideoAnalyzer.parseSpeed("speed 45 km h"), 45)
        XCTAssertNil(VideoAnalyzer.parseSpeed("999 km/h"))
        XCTAssertNil(VideoAnalyzer.parseSpeed("D 12:00"))
    }
}

@MainActor
final class VideoReadingLabelTests: XCTestCase {
    private var saved = AppLanguage.current
    override func setUp() { saved = AppLanguage.current }
    override func tearDown() { AppLanguage.current = saved }

    func testVehicleAgeUsesArabicNumberAgreement() {
        AppLanguage.current = .ar
        XCTAssertEqual(ReadingCell.years(1), "سنة واحدة")
        XCTAssertEqual(ReadingCell.years(2), "سنتان")
        XCTAssertTrue(ReadingCell.years(8).hasSuffix("سنوات"))
        XCTAssertTrue(ReadingCell.years(15).hasSuffix("سنة"))
        AppLanguage.current = .en
        XCTAssertEqual(ReadingCell.years(1), "1 year")
        XCTAssertEqual(ReadingCell.years(8), "8 years")
    }
}

/// Runs the detector on the bundled clips. The expected windows come from checking each clip
/// frame by frame; a change that moves an impact outside them is a regression.
final class BundledClipDetectionTests: XCTestCase {
    private func findings(_ id: String) async throws -> VideoFindings {
        let example = try XCTUnwrap(VideoExample.all.first { $0.id == id })
        let url = try XCTUnwrap(example.url)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "clip not found at \(url.path)")
        return try await VideoAnalyzer.analyze(url: url, markedImpact: example.reviewedImpact,
                                               fixedCamera: example.hasFixedCamera)
    }

    private func assertImpact(_ id: String, in window: ClosedRange<Double>, movingCamera: Bool) async throws {
        let f = try await findings(id)
        let t = try XCTUnwrap(f.impactTime, "\(id): no impact found")
        XCTAssertTrue(window.contains(t), "\(id): impact at \(t) s, expected \(window)")
        XCTAssertEqual(f.cameraMoving, movingCamera, "\(id): camera type")
    }

    func testRearEndIntoTruck() async throws {
        try await assertImpact("rearEndTruck", in: 5.8...6.5, movingCamera: true)
        let f = try await findings("rearEndTruck")
        XCTAssertEqual(f.overlaySpeedKmh, 114, "speed printed on the dashcam overlay")
    }

    func testSuddenLaneChange() async throws {
        try await assertImpact("laneChange", in: 3.9...4.6, movingCamera: true)
    }

    func testHighwayChainCollision() async throws {
        try await assertImpact("pileup", in: 4.5...5.5, movingCamera: true)
    }

    func testMotorcycleIntoVan() async throws {
        // A dashcam whose car stops after the crash: still a camera in a vehicle.
        try await assertImpact("motorcycleVan", in: 0.9...1.45, movingCamera: true)
    }

    func testFrontalBarrierTest() async throws {
        try await assertImpact("frontalBarrier", in: 3.55...3.95, movingCamera: false)
    }

    /// The vehicle reaches the person at about 2.5 s; the detector finds it on its own.
    func testNightPedestrianFoundByTheDetector() async throws {
        try await assertImpact("nightPedestrian", in: 2.0...2.7, movingCamera: false)
        let f = try await findings("nightPedestrian")
        XCTAssertFalse(f.impactMarked)
    }

    /// The sedan reaches the fallen man at about 5.8 s. Found only as a fixed camera, with medium
    /// confidence: traffic coming toward a police camera otherwise reads as a dashcam.
    func testFallenPedestrianFoundAsAFixedCamera() async throws {
        try await assertImpact("fallenPedestrian", in: 5.4...6.1, movingCamera: false)
    }

    /// The detector misses this small, distant impact (it peaks 1.3 s late, as a car passes), so
    /// the reviewed time is used and the detector's own guess is kept for the screen to show.
    func testReviewedImpactsReplaceTheDetector() async throws {
        for id in ["sedanPedestrian"] {
            let example = try XCTUnwrap(VideoExample.all.first { $0.id == id })
            let reviewed = try XCTUnwrap(example.reviewedImpact)
            let f = try await findings(id)
            XCTAssertTrue(f.impactMarked, id)
            XCTAssertFalse(f.cameraMoving, "\(id): a police security camera is fixed")
            XCTAssertEqual(try XCTUnwrap(f.impactTime), reviewed, accuracy: 0.1, id)
            XCTAssertNotNil(f.detectedImpactTime, "\(id): the detector's guess is kept")
        }
    }
}

@MainActor
final class VideoExampleCatalogueTests: XCTestCase {
    func testEveryExampleHasItsClipAndValidOutcome() throws {
        let ids = VideoExample.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "example ids are unique")
        for example in VideoExample.all {
            let url = try XCTUnwrap(example.url, example.id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(example.id): \(url.path)")
            XCTAssertNotEqual(example.title, "video.example.\(example.id)", "\(example.id): title is missing")
            XCTAssertNotEqual(example.sourceNote, "video.example.\(example.id).note", "\(example.id): note is missing")
            XCTAssertTrue(Set(example.facts.keys).isDisjoint(with: example.seen.keys),
                          "\(example.id): a value is either from the source or seen on review")
        }
    }

    func testEveryGroupHasClipsAndReportedHarmIsListedFirst() {
        for group in VideoExample.Group.allCases {
            XCTAssertTrue(VideoExample.all.contains { $0.group == group }, group.rawValue)
        }
        XCTAssertEqual(VideoExample.Group.allCases.first, .severe)
        XCTAssertTrue(VideoExample.all.allSatisfy { ($0.group == .severe) == ($0.reportedHarm != nil) })
    }

    /// Facts use the codes the model was trained on; a typo would silently become "unknown".
    func testFactsUseKnownCodes() {
        for example in VideoExample.all {
            let merged = example.seen.merging(example.facts) { _, fact in fact }
            let user = merged["road_user"] ?? "car"
            for (feature, code) in merged {
                if VideoModel.numeric.contains(feature) {
                    XCTAssertNotNil(Int(code), "\(example.id): \(feature)")
                } else {
                    XCTAssertNotNil(PredictorModel.defaults[feature], "\(example.id): unknown input \(feature)")
                    XCTAssertNotEqual(FeatureLabels.option(feature, code: code), code, "\(example.id): \(feature) = \(code)")
                    if let allowed = PredictorModel.allowed(feature, roadUser: user) {
                        XCTAssertTrue(allowed.contains(code), "\(example.id): \(feature) = \(code) for \(user)")
                    }
                }
            }
        }
    }

    func testStruckPedestriansAreThePersonScored() {
        for example in VideoExample.all where example.icon.hasPrefix("figure") {
            let merged = example.seen.merging(example.facts) { _, fact in fact }
            XCTAssertEqual(merged["road_user"], "pedestrian", example.id)
            XCTAssertEqual(merged["person_role"], "non_motorist", example.id)
            XCTAssertEqual(merged["collision_type"], "pedestrian_cyclist", example.id)
        }
    }
}
