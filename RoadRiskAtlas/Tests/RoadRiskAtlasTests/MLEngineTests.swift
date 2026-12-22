import XCTest
@testable import RoadRiskAtlas

final class MLEngineTests: XCTestCase {
    func testModelDiscoveryFollowsRelocatedExecutableWhenBuildPathIsGone() throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let root = workspace.appendingPathComponent("road_accident_ml_starter")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("ml_server.py"))
        try Data("{}".utf8).write(to: root.appendingPathComponent("active_model.json"))
        let executable = workspace.appendingPathComponent("RoadRiskAtlas/dist/AccidentIQ.app/Contents/MacOS/RoadRiskAtlas")
        let found = MLEngine.mlRoot(
            environment: [:], resourceURL: nil, executableURL: executable,
            sourceFileURL: workspace.appendingPathComponent("old/missing/RoadRiskAtlas/Sources/RoadRiskAtlas/MLEngine.swift")
        )
        XCTAssertEqual(found?.standardizedFileURL, root.standardizedFileURL)
        XCTAssertTrue(MLEngine.nearbyMLRoots(executableURL: executable).contains(root))
    }

    func testIncompleteBundledModelFallsBackToWorkspace() throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let resource = workspace.appendingPathComponent("RoadRiskAtlas/dist/AccidentIQ.app/Contents/Resources")
        let root = workspace.appendingPathComponent("road_accident_ml_starter")
        try FileManager.default.createDirectory(at: resource.appendingPathComponent("ml"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: resource.appendingPathComponent("ml/ml_server.py"))
        try Data().write(to: root.appendingPathComponent("ml_server.py"))
        try Data("{}".utf8).write(to: root.appendingPathComponent("active_model.json"))
        let found = MLEngine.mlRoot(
            environment: [:], resourceURL: resource,
            executableURL: resource.deletingLastPathComponent().appendingPathComponent("MacOS/RoadRiskAtlas")
        )
        XCTAssertEqual(found?.standardizedFileURL, root.standardizedFileURL)
    }

    @MainActor
    func testRealModelStartsAndReturnsPredictionAndProfile() async throws {
        guard ProcessInfo.processInfo.environment["RRA_RUN_ML_INTEGRATION"] == "1" else {
            throw XCTSkip("Run with RRA_RUN_ML_INTEGRATION=1 after setup_ml.sh to verify the real ML bundle.")
        }
        let engine = MLEngine()
        defer { engine.stop() }
        await engine.start()
        guard engine.isReady else {
            XCTFail("ML startup failed: \(engine.state)\n\(engine.diagnostics)")
            return
        }
        let meta = try XCTUnwrap(engine.meta)
        XCTAssertFalse(meta.features.isEmpty)
        XCTAssertEqual(meta.classes, ["Uninjured", "Minor", "Serious", "Fatal"])
        XCTAssertEqual(meta.decisionPolicy, "selective_injury_triage")
        XCTAssertEqual(Set(meta.features), Set(FeatureLabels.order))
        XCTAssertTrue(meta.metrics?.gates?.passed ?? false)
        let inputs = PredictorModel().inputs()
        let prediction = try await engine.predict(inputs)
        XCTAssertTrue(meta.classes.contains(prediction.severity))
        XCTAssertNotNil(prediction.decision)
        XCTAssertEqual(prediction.riskDrivers?.drivers.count, 14)
        XCTAssertEqual(prediction.warnings ?? [], [])
        XCTAssertEqual(meta.classes.map { prediction.probability($0) }.reduce(0, +), 1, accuracy: 0.000001)
        let profile = try await engine.profile(inputs, vary: "hour")
        XCTAssertEqual(profile.count, 24)
        XCTAssertEqual(profile.compactMap { $0.value.number }, (0..<24).map(Double.init))
        let matchingPoint = try XCTUnwrap(profile.first { $0.value.number == Double(inputs["hour"] as! Int) })
        XCTAssertEqual(matchingPoint.prediction.severity, prediction.severity)
        for label in meta.classes {
            XCTAssertEqual(matchingPoint.prediction.probability(label), prediction.probability(label), accuracy: 0.000001)
        }
        engine.stop()
        XCTAssertFalse(engine.isReady)
        XCTAssertNil(engine.meta)
    }

    func testHandshakeWaitsForCompletePortLine() async {
        let collector = HandshakeCollector()
        collector.feed("PORT=51")
        let incomplete = await collector.waitForPort(timeout: 0.01)
        XCTAssertEqual(incomplete, .timeout)
        collector.feed("234\n")
        let complete = await collector.waitForPort(timeout: 1)
        XCTAssertEqual(complete, .port(51_234))
    }

    func testHandshakeIgnoresInvalidPortsAndUnrelatedOutput() async {
        let collector = HandshakeCollector()
        collector.feed("Loading model\nPORT=0\nPORT=99999\nPORT=abc\n")
        let invalid = await collector.waitForPort(timeout: 0.01)
        XCTAssertEqual(invalid, .timeout)
        collector.feed("PORT=43210\r\n")
        let valid = await collector.waitForPort(timeout: 1)
        XCTAssertEqual(valid, .port(43_210))
    }

    func testCancelledWaitReturnsPromptly() async {
        let collector = HandshakeCollector()
        let task = Task { await collector.waitForPort(timeout: 180) }
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result, .cancelled)
    }

    func testStopCancelsHandshakeWithoutTaskCancellation() async {
        let collector = HandshakeCollector()
        let task = Task { await collector.waitForPort(timeout: 180) }
        collector.cancel()
        let result = await task.value
        XCTAssertEqual(result, .cancelled)
    }

    func testExitedServerCannotAdvertiseAUsablePort() async {
        let collector = HandshakeCollector()
        collector.feed("PORT=43210\n")
        collector.terminated()
        let result = await collector.waitForPort(timeout: 1)
        XCTAssertEqual(result, .exited)
    }

    func testModelErrorSurvivesTrailingPortAndExit() async {
        let collector = HandshakeCollector()
        collector.feed("ERROR=Missing model\nPORT=43210\n")
        collector.terminated()
        let result = await collector.waitForPort(timeout: 1)
        XCTAssertEqual(result, .modelError("Missing model"))
    }

    func testLargeOutputPreservesRecentDiagnosticsAndNextHandshake() async {
        let collector = HandshakeCollector()
        collector.feed(String(repeating: "x", count: 100_000))
        collector.feed("\nPORT=43210\n")
        collector.feedError(String(repeating: "a", count: 100_000))
        collector.feedError("latest failure")
        XCTAssertLessThanOrEqual(collector.errorTail.count, 1500)
        XCTAssertTrue(collector.errorTail.hasSuffix("latest failure"))
        let result = await collector.waitForPort(timeout: 1)
        XCTAssertEqual(result, .port(43_210))
    }

    func testInterpreterProbeTimesOutInsteadOfBlockingStartup() throws {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try "#!/bin/sh\nexec /bin/sleep 30\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        defer { try? FileManager.default.removeItem(at: script) }
        let started = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(MLEngine.canImportMLStack(script.path, timeout: 0.15))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 2)
    }

    func testExpandPythonCandidateRejectsSourceScriptsAndExpandsVenvDirectories() throws {
        XCTAssertTrue(MLEngine.expandPythonCandidate("/tmp/ml_server.py").isEmpty)
        XCTAssertTrue(MLEngine.expandPythonCandidate("/tmp/network.pt").isEmpty)
        XCTAssertTrue(MLEngine.expandPythonCandidate("   ").isEmpty)

        let venvDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: venvDir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: venvDir) }

        let expanded = MLEngine.expandPythonCandidate(venvDir.path)
        XCTAssertTrue(expanded.contains(venvDir.standardizedFileURL.appendingPathComponent("bin/python").path))
    }

    func testRuntimeProbeRequiresTorchAndCatBoost() {
        XCTAssertEqual(MLEngine.requiredModules, ["torch", "catboost", "pandas", "numpy", "scipy"])
        XCTAssertTrue(MLEngine.fallbackRequirements.contains { $0.hasPrefix("torch") })
        XCTAssertFalse(MLEngine.fallbackRequirements.contains { $0.hasPrefix("joblib") })
        XCTAssertGreaterThanOrEqual(MLEngine.installTimeout, 600)
    }
}
