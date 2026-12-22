import AVFoundation
import Combine
import CoreGraphics
import Foundation
import OSLog
import UniformTypeIdentifiers

/// Where a model input on the video screen came from, shown next to every value.
enum InputOrigin: Equatable {
    /// Read from the clip, with the evidence (a localisation key) and a confidence from 0 to 1.
    case video(confidence: Double, evidence: String)
    /// Stated by the source of a bundled example (its title or test description).
    case source
    /// Plainly visible in a bundled example, though its source does not say it (found on review).
    case reviewed
    /// Chosen by the user.
    case user
    /// Not visible in a video: the typical case, which the user can change.
    case assumed
}

/// Live playback state kept apart so only the player controls and timeline redraw while playing.
@MainActor
final class Playhead: ObservableObject {
    @Published var time: Double = 0
    @Published var duration: Double = 0
    @Published var isPlaying: Bool = false
    @Published var isMuted: Bool = true
    @Published var rate: Float = 1.0
    @Published var posterFrame: CGImage?
}

/// A still of the clip around the impact, for the strip under the timeline.
struct KeyFrame: Identifiable {
    enum Moment: String { case before, impact, after }
    let moment: Moment
    let time: Double
    let image: CGImage
    var id: String { moment.rawValue }
}

/// One crash clip: its analysis, the model inputs read from it, and the model's answer.
@MainActor
final class VideoModel: ObservableObject {
    enum Clip: Equatable {
        case example(VideoExample)
        case file(URL)

        var url: URL? {
            switch self {
            case .example(let e): return e.url
            case .file(let url): return url
            }
        }

        var example: VideoExample? {
            if case .example(let e) = self { return e }
            return nil
        }

        var title: String {
            switch self {
            case .example(let e): return e.title
            case .file(let url): return url.deletingPathExtension().lastPathComponent
            }
        }
    }

    enum Phase: Equatable {
        case idle
        case analyzing(Double)
        case done
        case failed(String)
    }

    static let minimumConfidence = 0.3
    /// The usual limit on US highways, in mph.
    static let highwayLimit = "65"
    nonisolated static let numeric: [String] = ["speed_limit", "hour", "vehicle_age"]
    static let defaultNumbers: [String: Int] = ["speed_limit": 35, "hour": 17, "vehicle_age": 8]

    @Published private(set) var clip: Clip?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var findings: VideoFindings?
    @Published private(set) var values: [String: String] = PredictorModel.defaults
    @Published private(set) var numbers: [String: Int] = VideoModel.defaultNumbers
    @Published private(set) var origins: [String: InputOrigin] = [:]
    @Published private(set) var result: Prediction?
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    /// Stills one second before, at and after the impact.
    @Published private(set) var keyFrames: [KeyFrame] = []
    /// The same crash with one thing changed, for the clip on screen.
    @Published private(set) var whatIfs: [WhatIfResult] = []
    /// The model's chance of a serious or fatal injury for each example, for the library.
    @Published private(set) var scores: [String: Double] = [:]

    let player = AVPlayer()
    let playhead = Playhead()

    private var overrides: [String: String] = [:]
    private var cache: [String: VideoFindings] = [:]
    private let stored = VideoFindingsStore.load()
    private static let log = Logger(subsystem: "AccidentIQ", category: "video")
    private var analysis: Task<Void, Never>?
    private var stills: Task<Void, Never>?
    private var posterTask: Task<Void, Never>?
    private var durationTask: Task<Void, Never>?
    private var prediction: Task<Void, Never>?
    private var scoring: Task<Void, Never>?
    /// The model the library's figures (or the request in flight) belong to.
    private var scoredKey: String?
    private var cancellables: Set<AnyCancellable> = []
    private var requestID = 0
    private(set) var resultKey: String?

    init() {
        player.isMuted = true
        playhead.isMuted = true
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let seconds = time.seconds
                if seconds.isFinite { self.playhead.time = max(0, seconds) }
                if let itemDur = self.player.currentItem?.duration.seconds,
                   itemDur.isFinite, itemDur > 0, abs(self.playhead.duration - itemDur) > 0.05 {
                    self.playhead.duration = itemDur
                }
            }
        }
        player.publisher(for: \.timeControlStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                self?.playhead.isPlaying = (status == .playing)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
                self.playhead.isPlaying = false
                if self.playhead.duration > 0 { self.playhead.time = self.playhead.duration }
            }
            .store(in: &cancellables)
    }

    var hasOverrides: Bool { !overrides.isEmpty }

    var inputKey: String {
        values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "|")
            + numbers.sorted { $0.key < $1.key }.map { "|\($0.key)=\($0.value)" }.joined()
    }

    func inputs() -> [String: Any] { Inputs(values: values, numbers: numbers, origins: origins).payload }

    // MARK: Opening clips

    func open(_ example: VideoExample) { open(.example(example)) }

    /// A file the user chose or dropped. Only movies are accepted.
    func open(file url: URL) {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .movie) else {
            clip = .file(url)
            reset()
            phase = .failed("video.err.notVideo")
            return
        }
        open(.file(url))
    }

    private func open(_ next: Clip) {
        guard next != clip else { return }
        analysis?.cancel()
        stills?.cancel()
        posterTask?.cancel()
        durationTask?.cancel()
        player.pause()
        clip = next
        reset()
        guard let url = next.url, FileManager.default.isReadableFile(atPath: url.path) else {
            phase = .failed("video.err.missing")
            return
        }
        playhead.duration = next.example?.seconds ?? 0
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        loadDurationIfNeeded(url: url)
        loadPosterFrame(url: url, at: max(0, (next.example?.reviewedImpact ?? 1.5) - 1.5))
        if let known = cache[url.path] ?? next.example.flatMap(stored.findings) {
            finish(known)
            return
        }
        phase = .analyzing(0)
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in self?.progress(value, for: url) }
        }
        let marked = next.example?.reviewedImpact
        let fixedCamera = next.example?.hasFixedCamera ?? false
        analysis = Task { [weak self] in
            do {
                let found = try await VideoAnalyzer.analyze(url: url, markedImpact: marked, fixedCamera: fixedCamera,
                                                            progress: report)
                guard !Task.isCancelled, let self, self.clip?.url == url else { return }
                self.cache[url.path] = found
                self.finish(found)
            } catch is CancellationError {
                return
            } catch let failure as VideoAnalysisError {
                if self?.clip?.url == url { self?.phase = .failed(failure.messageKey) }
            } catch {
                if self?.clip?.url == url { self?.phase = .failed("video.err.unreadable") }
            }
        }
    }

    private func reset() {
        overrides = [:]
        findings = nil
        result = nil
        whatIfs = []
        resultKey = nil
        error = nil
        keyFrames = []
        playhead.time = 0
        playhead.duration = 0
        playhead.isPlaying = false
        playhead.posterFrame = nil
        recompute()
    }

    private func progress(_ value: Double, for url: URL) {
        guard clip?.url == url, case .analyzing = phase else { return }
        phase = .analyzing(value)
    }

    private func finish(_ found: VideoFindings) {
        findings = found
        phase = .done
        playhead.duration = found.duration
        recompute()
        let startTime = max(0, (found.impactTime ?? 0) - 1.5)
        seek(to: startTime)
        if let url = clip?.url { loadPosterFrame(url: url, at: startTime) }
        loadKeyFrames(found)
    }

    private func loadDurationIfNeeded(url: URL) {
        durationTask?.cancel()
        durationTask = Task { [weak self] in
            let asset = AVURLAsset(url: url)
            if let dur = try? await asset.load(.duration).seconds, dur.isFinite, dur > 0 {
                guard !Task.isCancelled, let self, self.clip?.url == url else { return }
                self.playhead.duration = dur
            }
        }
    }

    private func loadPosterFrame(url: URL, at seconds: Double) {
        posterTask?.cancel()
        posterTask = Task { [weak self] in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 720)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
            let image = try? await generator.image(at: target).image
            guard !Task.isCancelled, let self, self.clip?.url == url else { return }
            self.playhead.posterFrame = image
        }
    }

    private func loadKeyFrames(_ found: VideoFindings) {
        guard let impact = found.impactTime, let url = clip?.url else { return }
        let end = max(0, found.duration - 0.05)
        let moments: [(KeyFrame.Moment, Double)] = [(.before, max(0, impact - 1)), (.impact, impact), (.after, min(end, impact + 1))]
        stills = Task { [weak self] in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            var frames: [KeyFrame] = []
            for (moment, time) in moments {
                guard !Task.isCancelled else { return }
                if let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image {
                    frames.append(KeyFrame(moment: moment, time: time, image: image))
                }
            }
            guard !Task.isCancelled, let self, self.clip?.url == url else { return }
            self.keyFrames = frames
        }
    }

    // MARK: Playback

    static let playbackRates: [Float] = [0.25, 0.5, 1.0, 1.5]

    func seek(to seconds: Double) {
        let upper = max(playhead.duration, findings?.duration ?? 0)
        let clamped = upper > 0 ? min(max(0, seconds), upper) : max(0, seconds)
        let time = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        playhead.time = clamped
    }

    func togglePlay() {
        if playhead.isPlaying || player.timeControlStatus == .playing {
            player.pause()
        } else {
            let dur = max(playhead.duration, findings?.duration ?? 0)
            if dur > 0, playhead.time >= dur - 0.12 {
                seek(to: 0)
            }
            player.play()
            player.rate = playhead.rate
        }
    }

    func step(by delta: Double) {
        player.pause()
        seek(to: playhead.time + delta)
    }

    func toggleMute() {
        player.isMuted.toggle()
        playhead.isMuted = player.isMuted
    }

    func setRate(_ rate: Float) {
        playhead.rate = rate
        if playhead.isPlaying || player.timeControlStatus == .playing {
            player.rate = rate
        }
    }

    /// Plays from just before the impact.
    func replayImpact() {
        seek(to: max(0, (findings?.impactTime ?? 0) - 1.5))
        player.play()
        player.rate = playhead.rate
    }

    // MARK: Inputs

    /// The user's choice for one input; numbers are passed as their digits.
    func set(_ feature: String, to code: String) {
        overrides[feature] = code
        recompute()
    }

    /// Back to what the clip and its source say.
    func clearOverrides() {
        overrides = [:]
        recompute()
    }

    /// Choices offered for an input, coherent with the road user (no seat belt on a motorcycle).
    func options(for feature: String, meta: MLMeta?) -> [String] {
        switch feature {
        case "speed_limit": return stride(from: 15, through: 75, by: 5).map(String.init)
        case "hour": return (0..<24).map(String.init)
        case "vehicle_age": return [0, 1, 2, 3, 5, 8, 10, 12, 15, 20, 25].map(String.init)
        default: break
        }
        if let allowed = PredictorModel.allowed(feature, roadUser: values["road_user"] ?? "car") {
            let order = meta?.featureOptions[feature] ?? Array(allowed)
            return order.filter(allowed.contains)
        }
        return meta?.featureOptions[feature] ?? [values[feature] ?? "unknown"]
    }

    /// The 24 model inputs, with where each came from.
    struct Inputs {
        var values: [String: String]
        var numbers: [String: Int]
        var origins: [String: InputOrigin]

        var payload: [String: Any] { payload(changing: [:]) }

        func payload(changing changes: [String: String]) -> [String: Any] {
            var out: [String: Any] = values
            for (key, value) in numbers { out[key] = value }
            for (key, code) in changes { out[key] = VideoModel.numeric.contains(key) ? (Int(code) ?? out[key] as Any) : code }
            return out
        }
    }

    private func recompute() {
        let next = Self.resolve(findings: findings, example: clip?.example, overrides: overrides)
        values = next.values
        numbers = next.numbers
        origins = next.origins
    }

    /// Defaults first, then what the clip shows, then what its source states, then the user.
    static func resolve(findings: VideoFindings?, example: VideoExample?, overrides: [String: String] = [:]) -> Inputs {
        var next = Inputs(values: PredictorModel.defaults, numbers: defaultNumbers, origins: [:])
        for key in Array(next.values.keys) + numeric { next.origins[key] = .assumed }

        func apply(_ key: String, _ code: String, _ origin: InputOrigin) {
            if numeric.contains(key) {
                guard let n = Int(code) else { return }
                next.numbers[key] = n
            } else {
                next.values[key] = code
            }
            next.origins[key] = origin
        }

        for (key, estimate) in findings?.estimates ?? [:] where estimate.confidence >= minimumConfidence {
            apply(key, estimate.code, .video(confidence: estimate.confidence, evidence: estimate.evidence))
        }
        if findings != nil, let example {
            if example.isHighway {
                apply("speed_limit", highwayLimit, .video(confidence: 0.6, evidence: "video.ev.namedHighway"))
            }
            for (key, code) in example.seen { apply(key, code, .reviewed) }
            for (key, code) in example.facts { apply(key, code, .source) }
            if let speed = example.speedLimit { apply("speed_limit", String(speed), .source) }
            if let age = example.vehicleAge { apply("vehicle_age", String(age), .source) }
        }
        for (key, code) in overrides { apply(key, code, .user) }

        // Keep the person coherent with the road user: a rider wears a helmet, not a belt.
        let roadUser = next.values["road_user"] ?? "car"
        for feature in ["person_role", "protection", "airbag", "ejection"] {
            guard let allowed = PredictorModel.allowed(feature, roadUser: roadUser),
                  let current = next.values[feature], !allowed.contains(current) else { continue }
            let preferred = ["driver", "non_motorist", "belt", "helmet", "not_deployed", "not_ejected", "not_applicable"]
            next.values[feature] = preferred.first(where: allowed.contains) ?? allowed.sorted().first
            next.origins[feature] = .assumed
        }
        return next
    }

    // MARK: Prediction

    /// Debounced, like the Predict screen: quick edits send one request.
    func schedule(engine: any VideoPredictionServing) {
        guard phase == .done else { return }
        let key = inputKey
        guard key != resultKey || error != nil else { return }
        requestID += 1
        let id = requestID
        prediction?.cancel()
        guard engine.isReady else {
            busy = false
            return
        }
        busy = true
        let current = Inputs(values: values, numbers: numbers, origins: origins)
        let changes = WhatIf.candidates(values: values, numbers: numbers)
        prediction = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 180_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            do {
                async let alternatives = Self.whatIfs(changes, for: current, engine: engine)
                let answer = try await engine.predict(current.payload)
                let others = await alternatives
                guard let self, id == self.requestID else { return }
                self.result = answer
                self.whatIfs = WhatIf.telling(others, now: answer.severeProbability)
                self.resultKey = key
                // Corrections belong to this clip's page; the library keeps the clip's own reading.
                if let example = self.clip?.example, !self.hasOverrides { self.scores[example.id] = answer.severeProbability }
                self.error = nil
                self.busy = false
            } catch {
                guard let self, id == self.requestID, !Task.isCancelled else { return }
                self.error = error.localizedDescription
                self.busy = false
            }
        }
    }

    /// The changed versions of the crash in one request. They are an extra: if they fail, the
    /// answer itself still shows.
    private static func whatIfs(_ changes: [WhatIf], for inputs: Inputs,
                                engine: any VideoPredictionServing) async -> [WhatIfResult] {
        do {
            let results = try await engine.predictBatch(changes.map { inputs.payload(changing: $0.changes) })
            guard results.count == changes.count else { return [] }
            return zip(changes, results).map { WhatIfResult(change: $0, severe: $1.severeProbability) }
        } catch {
            if !(error is CancellationError) {
                log.error("What-if figures unavailable: \(error.localizedDescription, privacy: .public)")
            }
            return []
        }
    }

    /// Scores every bundled clip from its stored findings in one request, for the figure beside
    /// each row. Runs once per served model.
    func scoreLibrary(engine: any VideoPredictionServing, modelKey: String) {
        guard engine.isReady, modelKey != scoredKey else { return }
        scoredKey = modelKey
        scoring?.cancel()
        let known = VideoExample.all.compactMap { example in
            stored.findings(for: example).map { (example.id, Self.resolve(findings: $0, example: example).payload) }
        }
        guard !known.isEmpty else { return }
        scoring = Task { [weak self] in
            do {
                let results = try await engine.predictBatch(known.map(\.1))
                guard !Task.isCancelled, let self, results.count == known.count else { return }
                self.scores = Dictionary(uniqueKeysWithValues: zip(known.map(\.0), results.map(\.severeProbability)))
            } catch {
                guard !Task.isCancelled, let self else { return }
                // Figures are optional; the next ready engine tries again.
                self.scoredKey = nil
                Self.log.error("Clip scores unavailable: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// What the video screen asks of the model: one answer with its drivers, and quick batches.
typealias VideoPredictionServing = PredictionServing & ScenarioBatchServing
