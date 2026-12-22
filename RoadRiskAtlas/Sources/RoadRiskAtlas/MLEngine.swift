import Foundation
import Combine
import AppKit
import Darwin

/// Starts and talks to the local Python inference sidecar (ml/ml_server.py).
/// All predictions come from the validated CRSS hybrid bundle of road_accident_ml_starter
/// (PyTorch tabular ResNet + CatBoost, blended and temperature-calibrated).
@MainActor
final class MLEngine: ObservableObject {
    enum State: Equatable {
        case idle
        case starting(String)
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var meta: MLMeta?
    @Published private(set) var pythonPath: String?
    @Published private(set) var diagnostics: String = ""

    private var process: Process?
    private var port: Int?
    private var generation = 0
    private var handshake: HandshakeCollector?
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 45
        return URLSession(configuration: c)
    }()

    var isReady: Bool { state == .ready }

    // MARK: Lifecycle

    func start() async {
        if case .starting = state { return }
        if isReady { return }
        stop()
        let requestGeneration = generation
        let collector = HandshakeCollector()
        handshake = collector
        diagnostics = ""
        state = .starting(tr("engine.finding"))

        guard let root = Self.mlRoot() else {
            state = .failed(tr("engine.err.noRoot"))
            tearDownProcess()
            return
        }
        let script = root.appendingPathComponent("ml_server.py")

        let discovery = Task.detached(priority: .userInitiated) {
            Self.resolvePython(root: root, isCancelled: { collector.isCancelled })
        }
        var resolvedPython = await withTaskCancellationHandler {
            await discovery.value
        } onCancel: {
            collector.cancel()
        }
        guard requestGeneration == generation else { return }
        guard !Task.isCancelled, !collector.isCancelled else { stop(); return }

        if resolvedPython == nil {
            state = .starting(tr("engine.settingUp"))
            let bootstrap = Task.detached(priority: .userInitiated) {
                Self.provisionManagedPython(root: root, isCancelled: { collector.isCancelled })
            }
            let provisioned = await withTaskCancellationHandler {
                await bootstrap.value
            } onCancel: {
                collector.cancel()
            }
            guard requestGeneration == generation else { return }
            guard !Task.isCancelled, !collector.isCancelled else { stop(); return }
            resolvedPython = provisioned.python
            if resolvedPython == nil, !provisioned.diagnostics.isEmpty {
                diagnostics = provisioned.diagnostics
            }
        }

        guard let python = resolvedPython else {
            state = .failed(tr("engine.err.noPython"))
            tearDownProcess()
            return
        }
        pythonPath = python
        state = .starting(tr("engine.loading"))

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: python)
        proc.arguments = [script.path]
        proc.currentDirectoryURL = root
        var env = ProcessInfo.processInfo.environment
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        env["ML_ROOT"] = root.path
        proc.environment = env
        let out = Pipe(), err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        out.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil }
            else { collector.feed(String(decoding: data, as: UTF8.self)) }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil }
            else { collector.feedError(String(decoding: data, as: UTF8.self)) }
        }
        proc.terminationHandler = { [weak self] stopped in
            collector.terminated()
            Task { @MainActor [weak self] in
                guard let self, self.generation == requestGeneration, self.process === stopped else { return }
                // Startup reports its own failure below. Once ready, an unexpected
                // sidecar exit must also reach the UI so Retry becomes available.
                if self.isReady {
                    self.diagnostics = collector.errorTail
                    self.tearDownProcess()
                    self.meta = nil
                    self.state = .failed(collector.errorTail.isEmpty ? tr("engine.err.exited") : collector.errorTail)
                }
            }
        }

        do { try proc.run() } catch {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            state = .failed("\(tr("engine.err.launch")): \(error.localizedDescription)")
            tearDownProcess()
            return
        }
        process = proc

        let result = await collector.waitForPort(timeout: 180)
        guard requestGeneration == generation else { return }
        guard !Task.isCancelled, !collector.isCancelled else { stop(); return }
        diagnostics = collector.errorTail
        switch result {
        case .port(let p):
            port = p
            do {
                let loadedMeta: MLMeta = try await get("/meta")
                guard requestGeneration == generation else { return }
                guard !Task.isCancelled else { stop(); return }
                guard proc.isRunning else { throw EngineError(message: tr("engine.err.exited")) }
                meta = loadedMeta
                state = .ready
            } catch {
                guard requestGeneration == generation else { return }
                guard !Task.isCancelled else { stop(); return }
                state = .failed(error.localizedDescription)
            }
        case .modelError(let message):
            state = .failed(message)
        case .exited:
            state = .failed(collector.errorTail.isEmpty ? tr("engine.err.exited") : collector.errorTail)
        case .timeout:
            state = .failed(tr("engine.err.timeout"))
        case .cancelled:
            stop()
        }
        if case .failed = state { tearDownProcess() }
    }

    func stop() {
        tearDownProcess()
        meta = nil
        if state != .idle { state = .idle }
    }

    private func tearDownProcess() {
        generation += 1
        handshake?.cancel()
        handshake = nil
        process?.terminationHandler = nil
        (process?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        (process?.standardError as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
        port = nil
    }

    func restart() async {
        stop()
        await start()
    }

    // MARK: API

    func predict(_ inputs: [String: Any]) async throws -> Prediction {
        try await post("/predict", ["inputs": inputs])
    }

    /// Probabilities for many scenarios in one request (no risk drivers).
    func predictBatch(_ rows: [[String: Any]]) async throws -> [Prediction] {
        let r: BatchResponse = try await post("/predict_batch", ["rows": rows])
        return r.results
    }

    func profile(_ inputs: [String: Any], vary: String) async throws -> [ProfilePoint] {
        let r: ProfileResponse = try await post("/profile", ["inputs": inputs, "vary": vary])
        return r.points
    }

    // MARK: HTTP

    struct EngineError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func url(_ path: String) throws -> URL {
        guard let port else { throw EngineError(message: tr("engine.err.notRunning")) }
        return URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let requestGeneration = generation
        let (data, response) = try await session.data(from: try url(path))
        guard requestGeneration == generation else { throw CancellationError() }
        try Task.checkCancellation()
        return try decode(data, response)
    }

    private func post<T: Decodable>(_ path: String, _ body: [String: Any]) async throws -> T {
        let requestGeneration = generation
        var req = URLRequest(url: try url(path))
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: req)
        guard requestGeneration == generation else { throw CancellationError() }
        try Task.checkCancellation()
        return try decode(data, response)
    }

    private func decode<T: Decodable>(_ data: Data, _ response: URLResponse) throws -> T {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw EngineError(message: message ?? "HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Discovery

    nonisolated static func mlRoot(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        resourceURL: URL? = Bundle.main.resourceURL,
        executableURL: URL? = Bundle.main.executableURL,
        sourceFileURL: URL? = nil
    ) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = environment["RRA_ML_ROOT"] { candidates.append(URL(fileURLWithPath: env)) }
        if let res = resourceURL {
            candidates.append(res.appendingPathComponent("ml"))
            candidates.append(res)
        }
        // Prefer the current executable's workspace after moving the project.
        // #filePath can still point at the original build machine or directory.
        candidates += nearbyMLRoots(executableURL: executableURL)
        let packageRoot = (sourceFileURL ?? URL(fileURLWithPath: #filePath))
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let workspaceRoot = packageRoot.deletingLastPathComponent()
        candidates.append(workspaceRoot.appendingPathComponent("road_accident_ml_starter"))
        candidates.append(packageRoot.appendingPathComponent("dist/AccidentIQ.app/Contents/Resources/ml"))
        return candidates.first {
            fm.fileExists(atPath: $0.appendingPathComponent("ml_server.py").path) &&
            fm.fileExists(atPath: $0.appendingPathComponent("active_model.json").path)
        }
    }

    nonisolated static func nearbyMLRoots(executableURL: URL?) -> [URL] {
        guard let executableURL else { return [] }
        var directory = executableURL.deletingLastPathComponent().standardizedFileURL
        var roots: [URL] = []
        // Covers app bundles and Xcode/SwiftPM build directories without a
        // recursive filesystem scan. Only known sibling model paths are tested.
        for _ in 0..<10 {
            roots.append(directory.appendingPathComponent("road_accident_ml_starter", isDirectory: false))
            let parent = directory.deletingLastPathComponent()
            if parent == directory { break }
            directory = parent
        }
        return roots
    }

    /// Expands a user-selected or configured path (executable, `.venv` directory, `bin` directory,
    /// project folder, or `.app` bundle) into concrete Python interpreter paths, rejecting `.py` scripts.
    nonisolated static func expandPythonCandidate(_ rawPath: String) -> [String] {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        let ext = url.pathExtension.lowercased()
        if ["py", "pyc", "pyo", "json", "cbm", "pt", "joblib", "sh", "txt", "md", "csv"].contains(ext) {
            return []
        }
        if ext == "app" {
            return [url.appendingPathComponent("Contents/MacOS/Python").path]
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return [
                url.appendingPathComponent("bin/python").path,
                url.appendingPathComponent("bin/python3").path,
                url.appendingPathComponent(".venv/bin/python").path,
                url.appendingPathComponent("venv/bin/python").path,
                url.appendingPathComponent("python").path,
                url.appendingPathComponent("python3").path,
            ]
        }
        return [url.path]
    }

    /// Python modules the sidecar imports; an interpreter is usable only if all of them load.
    nonisolated static let requiredModules = ["torch", "catboost", "pandas", "numpy", "scipy"]

    /// Packages installed when the app provisions its own runtime and requirements-inference.txt is missing.
    nonisolated static let fallbackRequirements = [
        "torch>=2.3,<3", "catboost>=1.2.7,<2", "pandas>=2.1,<3", "numpy>=1.26,<3", "scipy>=1.11,<2",
    ]

    /// PyTorch wheels are large; the first provisioning can take several minutes on a slow link.
    nonisolated static let installTimeout: TimeInterval = 1_200

    /// First interpreter that can really import the ML stack (torch, catboost, pandas, numpy, scipy).
    nonisolated static func resolvePython(root: URL, isCancelled: () -> Bool = { false }) -> String? {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let saved = UserDefaults.standard.string(forKey: "pythonPath")
        let savedExpanded = saved.map(expandPythonCandidate) ?? []

        var rawCandidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["RRA_PYTHON"] {
            rawCandidates += expandPythonCandidate(env)
        }
        rawCandidates += savedExpanded

        // Prefer managed Application Support runtimes before Desktop/Downloads .venv paths
        // so ad-hoc Xcode rebuilds never stall on macOS TCC folder prompts and moving the
        // project folder never invalidates the interpreter path.
        rawCandidates += [
            "\(home)/Library/Application Support/AccidentIQ/venv/bin/python",
            "\(home)/Library/Application Support/RoadRiskAtlas/venv/bin/python",
        ]

        if let res = Bundle.main.resourceURL,
           let data = try? Data(contentsOf: res.appendingPathComponent("runtime.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = json["python"] as? [String] {
            for item in list { rawCandidates += expandPythonCandidate(item) }
        }

        rawCandidates.append(root.appendingPathComponent(".venv/bin/python").path)
        rawCandidates += nearbyMLRoots(executableURL: Bundle.main.executableURL).map {
            $0.appendingPathComponent(".venv/bin/python").path
        }
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let workspaceRoot = packageRoot.deletingLastPathComponent()
        rawCandidates.append(workspaceRoot.appendingPathComponent("road_accident_ml_starter/.venv/bin/python").path)

        rawCandidates += [
            "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/3.13/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/3.11/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
            "/opt/homebrew/bin/python3.12", "/opt/homebrew/bin/python3.13",
            "/opt/homebrew/bin/python3.11", "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3.12", "/usr/local/bin/python3.13",
            "/usr/local/bin/python3.11", "/usr/local/bin/python3",
            "\(home)/miniforge3/bin/python3", "\(home)/miniconda3/bin/python3",
            "\(home)/anaconda3/bin/python3", "\(home)/.pyenv/shims/python3",
            "/usr/bin/python3",
        ]

        if saved != nil, savedExpanded.isEmpty {
            UserDefaults.standard.removeObject(forKey: "pythonPath")
        }

        var seen = Set<String>()
        for path in rawCandidates where seen.insert(path).inserted && fm.isExecutableFile(atPath: path) {
            if isCancelled() { return nil }
            if canImportMLStack(path, isCancelled: isCancelled) {
                if saved != nil, !savedExpanded.contains(path) {
                    UserDefaults.standard.removeObject(forKey: "pythonPath")
                }
                return path
            }
        }
        return nil
    }

    /// Automatically provisions `~/Library/Application Support/AccidentIQ/venv` when no
    /// ready ML runtime is found yet, so launching the app works without manual CLI steps.
    nonisolated static func provisionManagedPython(
        root: URL,
        isCancelled: () -> Bool = { false }
    ) -> (python: String?, diagnostics: String) {
        if ProcessInfo.processInfo.environment["RRA_DISABLE_AUTO_PROVISION"] == "1" {
            return (nil, "")
        }
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let baseCandidates = [
            "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3",
            "/opt/homebrew/bin/python3.12", "/usr/local/bin/python3.12",
            "/Library/Frameworks/Python.framework/Versions/3.13/bin/python3",
            "/opt/homebrew/bin/python3.13", "/usr/local/bin/python3.13",
            "/Library/Frameworks/Python.framework/Versions/3.11/bin/python3",
            "/opt/homebrew/bin/python3.11", "/usr/local/bin/python3.11",
            "/opt/homebrew/bin/python3", "/usr/local/bin/python3",
            "/usr/bin/python3",
        ]
        var seen = Set<String>()
        let basePython = baseCandidates.first { path in
            guard seen.insert(path).inserted, fm.isExecutableFile(atPath: path), !isCancelled() else { return false }
            return runCommand(
                executable: path,
                arguments: ["-c", "import sys, venv; raise SystemExit(sys.version_info < (3, 11))"],
                timeout: 10,
                isCancelled: isCancelled
            ).succeeded
        }
        guard let basePython, !isCancelled() else { return (nil, "") }

        let venvDir = URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/AccidentIQ/venv", isDirectory: true)
        let venvPy = venvDir.appendingPathComponent("bin/python").path

        let healthyVenv = fm.isExecutableFile(atPath: venvPy) && runCommand(
            executable: venvPy,
            arguments: ["-c", "import sys, pip; raise SystemExit(sys.version_info < (3, 11))"],
            timeout: 10,
            isCancelled: isCancelled
        ).succeeded

        if !healthyVenv {
            try? fm.removeItem(at: venvDir)
            try? fm.createDirectory(at: venvDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            let create = runCommand(
                executable: basePython,
                arguments: ["-m", "venv", venvDir.path],
                timeout: 60,
                isCancelled: isCancelled
            )
            if !create.succeeded || isCancelled() {
                return (nil, create.stderr)
            }
        }

        let reqFile = root.appendingPathComponent("requirements-inference.txt")
        let pipArgs: [String]
        if fm.fileExists(atPath: reqFile.path) {
            pipArgs = ["-m", "pip", "install", "--only-binary=:all:", "-r", reqFile.path]
        } else {
            pipArgs = ["-m", "pip", "install", "--only-binary=:all:"] + fallbackRequirements
        }
        let install = runCommand(
            executable: venvPy,
            arguments: pipArgs,
            timeout: installTimeout,
            isCancelled: isCancelled
        )
        guard install.succeeded, !isCancelled(), canImportMLStack(venvPy, isCancelled: isCancelled) else {
            return (nil, install.stderr)
        }
        return (venvPy, "")
    }

    private nonisolated static func runCommand(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        isCancelled: () -> Bool
    ) -> (succeeded: Bool, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        p.standardError = errPipe
        let collector = HandshakeCollector()
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil }
            else { collector.feedError(String(decoding: data, as: UTF8.self)) }
        }
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch {
            errPipe.fileHandleForReading.readabilityHandler = nil
            return (false, error.localizedDescription)
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !isCancelled(), ProcessInfo.processInfo.systemUptime < deadline {
            if exited.wait(timeout: .now() + 0.1) == .success {
                errPipe.fileHandleForReading.readabilityHandler = nil
                return (!isCancelled() && p.terminationStatus == 0, collector.errorTail)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = nil
        if p.isRunning { p.terminate() }
        if exited.wait(timeout: .now() + 0.5) == .timedOut, p.isRunning {
            kill(p.processIdentifier, SIGKILL)
        }
        return (false, collector.errorTail)
    }

    nonisolated static func canImportMLStack(_ python: String, timeout: TimeInterval = 60,
                                           isCancelled: () -> Bool = { false }) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-c", "import " + requiredModules.joined(separator: ", ")]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch { return false }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !isCancelled(), ProcessInfo.processInfo.systemUptime < deadline {
            if exited.wait(timeout: .now() + 0.1) == .success {
                return !isCancelled() && p.terminationStatus == 0
            }
        }
        // A broken interpreter/import must not keep startup (or restart) pending
        // forever. This runs off the main thread and only owns this probe process.
        if p.isRunning { p.terminate() }
        if exited.wait(timeout: .now() + 0.5) == .timedOut, p.isRunning {
            kill(p.processIdentifier, SIGKILL)
        }
        return false
    }
}

/// Collects the `PORT=` / `ERROR=` handshake from the sidecar's stdout.
final class HandshakeCollector: @unchecked Sendable {
    enum Result: Equatable { case port(Int), modelError(String), exited, timeout, cancelled }

    private let lock = NSLock()
    private var buffer = ""
    private var errors = ""
    private var modelError: String?
    private var port: Int?
    private var exited = false
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
    }

    var errorTail: String {
        lock.lock(); defer { lock.unlock() }
        return String(errors.suffix(1500)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func feed(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        buffer += text
        // Pipe chunks are arbitrary: PORT=51 followed by 234\n is port 51234,
        // never port 51. Consume only complete lines and release old output.
        while let newline = buffer.firstIndex(where: \.isNewline) {
            parseLine(String(buffer[..<newline]))
            buffer.removeSubrange(...newline)
        }
        buffer = String(buffer.suffix(16_384))
    }

    private func parseLine(_ line: String) {
        if line.hasPrefix("PORT="), let p = Int(line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)),
           (1...65_535).contains(p) { port = p }
        if line.hasPrefix("ERROR=") { modelError = String(line.dropFirst(6).prefix(1500)) }
    }

    func feedError(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        errors = String((errors + text).suffix(16_384))
    }

    func terminated() {
        lock.lock(); defer { lock.unlock() }
        if !buffer.isEmpty { parseLine(buffer); buffer = "" }
        exited = true
    }

    private func snapshot() -> (Int?, String?, Bool, Bool) {
        lock.lock(); defer { lock.unlock() }
        return (port, modelError, exited, cancelled)
    }

    func waitForPort(timeout: TimeInterval) async -> Result {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            let (p, e, x, c) = snapshot()
            if c || Task.isCancelled { return .cancelled }
            if let e { return .modelError(e) }
            if x { return .exited }
            if let p { return .port(p) }
            do { try await Task.sleep(nanoseconds: 50_000_000) }
            catch { return .cancelled }
        }
        return .timeout
    }
}
