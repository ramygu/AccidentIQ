import AVFoundation
import CoreGraphics
import Foundation
import Vision

/// What a short crash clip shows, read on this Mac with Apple's Vision framework: when the impact
/// happens, how things moved before it, and the scene around it. Nothing leaves the computer.
///
/// The model was trained on police records, not on video, so every value here is an estimate with
/// a confidence. The screen shows them as estimates and lets the user correct any of them.
struct VideoFindings: Sendable, Equatable, Codable {
    /// One step of the motion timeline: `score` is how impact-like that moment is.
    struct Sample: Sendable, Equatable, Codable, Identifiable {
        let time: Double
        let score: Double
        let isCut: Bool
        var id: Double { time }
    }

    /// A model input read from the clip, with the evidence that supports it.
    struct Estimate: Sendable, Equatable, Codable {
        let code: String
        let confidence: Double
        /// Localisation key of the evidence ("video.ev.light").
        let evidence: String
    }

    /// Something the motion shows before the impact (fast approach, hard braking, a cut-in).
    struct Cue: Sendable, Equatable, Codable, Identifiable {
        let id: String
        let strength: Double
    }

    let duration: Double
    let samples: [Sample]
    let impactTime: Double?
    /// How clearly the detector itself found its impact (0…1).
    let impactConfidence: Double
    /// Where the detector put the impact. It differs from `impactTime` when the impact was marked.
    let detectedImpactTime: Double?
    /// The impact was marked by reviewing the clip frame by frame: a bundled example whose impact
    /// is too small or too far from the camera for the detector.
    let impactMarked: Bool
    /// The camera itself moves (a dashcam) rather than watching from a fixed point.
    let cameraMoving: Bool
    /// The camera's own vehicle takes the hit (a jolt of the whole picture at the impact).
    let cameraVehicleHit: Bool
    let estimates: [String: Estimate]
    let cues: [Cue]
    /// Speed burned into a dashcam picture, if any (km/h).
    let overlaySpeedKmh: Int?
    /// Scene labels with their highest confidence, for the evidence lines.
    let labels: [String: Double]
}

enum VideoAnalysisError: Error {
    case noVideoTrack, tooShort, unreadable

    /// Localisation key of the message shown to the user.
    var messageKey: String {
        switch self {
        case .noVideoTrack: return "video.err.noTrack"
        case .tooShort: return "video.err.short"
        case .unreadable: return "video.err.unreadable"
        }
    }
}

enum VideoAnalyzer {
    static let maxSeconds = 90.0
    static let maxFrames = 720
    static let analysisWidth: CGFloat = 480

    /// Reads the clip. `progress` runs on a background thread with values from 0 to 1. A
    /// `markedImpact` (seconds) replaces the detector's impact; the detector's own guess is kept.
    /// `fixedCamera` says the source is a fixed security camera, which motion alone cannot always
    /// tell apart from a dashcam on a calm road.
    static func analyze(url: URL, markedImpact: Double? = nil, fixedCamera: Bool = false,
                        progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> VideoFindings {
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw VideoAnalysisError.noVideoTrack }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration >= 0.6 else { throw VideoAnalysisError.tooShort }

        let frames = try await sampleFrames(asset: asset, span: min(duration, maxSeconds)) { progress(0.45 * $0) }
        guard frames.count >= 6 else { throw VideoAnalysisError.unreadable }

        var flows: [FlowStats?] = []
        flows.reserveCapacity(frames.count - 1)
        for i in 0..<(frames.count - 1) {
            try Task.checkCancellation()
            let cut = Self.isCut(frames[i], frames[i + 1])
            flows.append(cut ? nil : opticalFlow(from: frames[i], to: frames[i + 1]))
            if i % 8 == 0 { progress(0.45 + 0.45 * Double(i) / Double(frames.count - 1)) }
        }

        let motion = MotionTrack(frames: frames, flows: flows, marked: markedImpact, fixedCamera: fixedCamera)
        let labels = classifyScene(frames: frames, impact: motion.impactTime, duration: duration)
        progress(0.96)
        let overlay = await readOverlay(asset: asset)
        progress(1)
        return Inference(frames: frames, motion: motion, labels: labels, overlay: overlay).findings(duration: duration)
    }

    // MARK: Frames

    struct Frame {
        let time: Double
        let image: CGImage
        let luma: Double
        let highlight: Double
        let histogram: [Double]
        /// 64×36 brightness grid, for the frame-to-frame change.
        let grid: [Float]
        let skySaturation: Double
        let skyLuma: Double
    }

    static func sampleFrames(asset: AVAsset, span: Double, progress: (Double) -> Void) async throws -> [Frame] {
        let count = max(8, min(maxFrames, Int(span * 12)))
        let step = span / Double(count)
        let times = (0..<count).map { CMTime(seconds: Double($0) * step + step / 2, preferredTimescale: 600) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: analysisWidth, height: analysisWidth)
        let tolerance = CMTime(seconds: step / 3, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        var frames: [Frame] = []
        frames.reserveCapacity(count)
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard let image = try? result.image else { continue }
            frames.append(describe(image, time: ((try? result.actualTime) ?? result.requestedTime).seconds))
            if frames.count % 12 == 0 { progress(Double(frames.count) / Double(count)) }
        }
        return frames.sorted { $0.time < $1.time }
    }

    /// Brightness, highlights, a 16-bin brightness histogram and the colour of the top band (sky).
    static func describe(_ image: CGImage, time: Double) -> Frame {
        let w = 64, h = 36
        var px = [UInt8](repeating: 0, count: w * h * 4)
        if let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var luma = 0.0, highlight = 0.0, skySat = 0.0, skyLuma = 0.0
        var hist = [Double](repeating: 0, count: 16)
        var grid = [Float](repeating: 0, count: w * h)
        let skyRows = h * 3 / 10
        for y in 0..<h {
            for x in 0..<w {
                let o = (y * w + x) * 4
                let r = Double(px[o]) / 255, g = Double(px[o + 1]) / 255, b = Double(px[o + 2]) / 255
                let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
                luma += l
                grid[y * w + x] = Float(l)
                if l > 0.92 { highlight += 1 }
                hist[min(15, Int(l * 16))] += 1
                // CGContext rows start at the top of the image for this bitmap layout.
                if y < skyRows {
                    let mx = max(r, g, b), mn = min(r, g, b)
                    skySat += mx > 0 ? (mx - mn) / mx : 0
                    skyLuma += l
                }
            }
        }
        let n = Double(w * h), sky = Double(w * skyRows)
        return Frame(time: time, image: image, luma: luma / n, highlight: highlight / n,
                     histogram: hist.map { $0 / n }, grid: grid, skySaturation: skySat / sky, skyLuma: skyLuma / sky)
    }

    /// Mean absolute brightness change between two frames (0…1).
    static func change(_ a: Frame, _ b: Frame) -> Double {
        var sum: Float = 0
        for i in a.grid.indices { sum += abs(a.grid[i] - b.grid[i]) }
        return Double(sum) / Double(max(1, a.grid.count))
    }

    /// A change of camera angle (common in crash-test edits) is not an impact.
    static func isCut(_ a: Frame, _ b: Frame) -> Bool {
        var chi = 0.0
        for i in 0..<16 {
            let s = a.histogram[i] + b.histogram[i]
            if s > 0 { chi += pow(a.histogram[i] - b.histogram[i], 2) / s }
        }
        return chi > 0.42 || abs(a.luma - b.luma) > 0.22
    }

    // MARK: Optical flow

    struct FlowStats {
        let time: Double
        let dt: Double
        /// Camera motion: a pan (translation, frame widths per second) plus a zoom-like spread
        /// from the centre (`expansion`, per second), which is how driving forward looks.
        let global: SIMD2<Double>
        let expansion: Double
        /// 90th and 98th percentiles of motion the camera model does not explain (moving objects;
        /// the 98th catches small ones such as a motorcycle).
        let objectSpeed: Double
        let objectPeak: Double
        /// How sideways that object motion is (0 vertical … 1 horizontal).
        let lateralShare: Double
        /// Of the pixels that move, the share pointing away from the centre minus the share
        /// pointing toward it. Driving forward makes the whole scene stream outward (near 1);
        /// a car crossing a fixed camera's view does not (near 0).
        let outward: Double
        /// Mean speed of the pixels that move (frame widths per second).
        let movingSpeed: Double
        /// Object motion by direction, 8 bins of 45°.
        let directions: [Double]

        var globalSpeed: Double { (global.x * global.x + global.y * global.y).squareRoot() }
    }

    static func opticalFlow(from a: Frame, to b: Frame) -> FlowStats? {
        let request = VNGenerateOpticalFlowRequest(targetedCGImage: b.image, options: [:])
        request.computationAccuracy = .medium
        request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        do { try VNImageRequestHandler(cgImage: a.image, options: [:]).perform([request]) } catch { return nil }
        guard let buffer = request.results?.first?.pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let dt = max(1e-3, b.time - a.time)
        let scale = 1 / (Double(w) * dt)   // pixels per step -> frame widths per second

        var v: [SIMD2<Double>] = [], p: [SIMD2<Double>] = []
        for y in Swift.stride(from: 0, to: h, by: 4) {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Float.self)
            for x in Swift.stride(from: 0, to: w, by: 4) {
                v.append(SIMD2(Double(line[2 * x]), Double(line[2 * x + 1])) * scale)
                p.append(SIMD2(Double(x) - Double(w) / 2, Double(y) - Double(h) / 2) / Double(w))
            }
        }
        guard !v.isEmpty else { return nil }

        // Camera model v ≈ t + s·p, fitted robustly: median translation, then the median spread.
        let t = SIMD2(median(v.map(\.x)), median(v.map(\.y)))
        let spreads = v.indices.compactMap { i -> Double? in
            let d2 = p[i].x * p[i].x + p[i].y * p[i].y
            return d2 > 0.0144 ? ((v[i] - t) * p[i]).sum() / d2 : nil
        }
        let s = median(spreads)

        var outwardVotes = 0.0, movers = 0.0, moverSpeed = 0.0
        for i in v.indices {
            let speed = (v[i].x * v[i].x + v[i].y * v[i].y).squareRoot()
            let radius = (p[i].x * p[i].x + p[i].y * p[i].y).squareRoot()
            guard speed > 0.05, radius > 0.12 else { continue }
            movers += 1
            moverSpeed += speed
            let cosine = (v[i] * p[i]).sum() / (speed * radius)
            if cosine > 0.6 { outwardVotes += 1 } else if cosine < -0.6 { outwardVotes -= 1 }
        }

        var residual: [Double] = []
        residual.reserveCapacity(v.count)
        var horizontal = 0.0, vertical = 0.0
        var directions = [Double](repeating: 0, count: 8)
        for i in v.indices {
            let r = v[i] - t - s * p[i]
            let m = (r.x * r.x + r.y * r.y).squareRoot()
            residual.append(m)
            guard m > 0.08 else { continue }   // ignore jitter below 8% of the width per second
            horizontal += abs(r.x)
            vertical += abs(r.y)
            directions[(Int(((atan2(r.y, r.x) + .pi) / (2 * .pi)) * 8) % 8)] += m
        }
        return FlowStats(time: (a.time + b.time) / 2, dt: dt, global: t, expansion: s,
                         objectSpeed: percentile(residual, 0.9), objectPeak: percentile(residual, 0.995),
                         lateralShare: horizontal + vertical > 0 ? horizontal / (horizontal + vertical) : 0.5,
                         outward: movers > 0 ? outwardVotes / movers : 0,
                         movingSpeed: movers > 0 ? moverSpeed / movers : 0,
                         directions: directions)
    }

    // MARK: Scene

    static let sceneLabels: Set<String> = [
        "car", "automobile", "sportscar", "police_car", "truck", "semi_truck", "firetruck", "bus",
        "motorcycle", "bicycle", "people", "street", "road", "crosswalk", "building", "cityscape",
        "tree", "grass", "forest", "mountain", "farm", "desert", "snow", "blue_sky", "sky", "cloudy",
        "haze", "night_sky", "sunset_sunrise", "umbrella", "dashboard", "traffic_light", "bridge", "tunnel",
    ]

    static func classifyScene(frames: [Frame], impact: Double?, duration: Double) -> [String: Double] {
        let anchor = impact ?? duration / 2
        let wanted = [anchor - 1.2, anchor - 0.4, anchor + 0.6, duration * 0.2, duration * 0.8]
        var picked: [Frame] = []
        for t in wanted {
            if let f = frames.min(by: { abs($0.time - t) < abs($1.time - t) }), !picked.contains(where: { $0.time == f.time }) {
                picked.append(f)
            }
        }
        var best: [String: Double] = [:]
        for frame in picked {
            let request = VNClassifyImageRequest()
            guard (try? VNImageRequestHandler(cgImage: frame.image, options: [:]).perform([request])) != nil else { continue }
            for obs in request.results ?? [] where sceneLabels.contains(obs.identifier) {
                best[obs.identifier] = max(best[obs.identifier] ?? 0, Double(obs.confidence))
            }
        }
        return best
    }

    /// What a dashcam burns into the picture: the date and time, sometimes its own speed.
    struct Overlay: Sendable, Equatable {
        var stamp: DateComponents?
        var speedKmh: Int?
    }

    static func readOverlay(asset: AVAsset) async -> Overlay {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        var overlay = Overlay()
        guard let image = try? await generator.image(at: CMTime(seconds: 0.3, preferredTimescale: 600)).image else { return overlay }
        // Overlays sit in the top or bottom band. Revision 2 loads in a blink; the newest
        // revision first loads a large model, which takes half a minute.
        for band in [CGRect(x: 0, y: 0, width: 1, height: 0.22), CGRect(x: 0, y: 0.78, width: 1, height: 0.22)] {
            let request = VNRecognizeTextRequest()
            request.revision = VNRecognizeTextRequestRevision2
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]
            request.usesLanguageCorrection = false
            request.regionOfInterest = band
            guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { continue }
            for line in (request.results ?? []).compactMap({ $0.topCandidates(1).first?.string }) {
                if overlay.stamp == nil { overlay.stamp = parseTimestamp(line) }
                if overlay.speedKmh == nil { overlay.speedKmh = parseSpeed(line) }
            }
        }
        return overlay
    }

    /// "2025-02-13 12:40:51", "2024/10/04 08:00", "2025-01-23-08-36.13", and the US police
    /// cameras' "07-03-2024 Wed 04:38:00 PM" and "2024-04-28 12:48:53 AM".
    static func parseTimestamp(_ text: String) -> DateComponents? {
        let time = #"[\sT_-]+(?:[A-Za-z]{3}\s+)?(\d{1,2})\s*[:.-]\s*(\d{2})(?:\s*[:.\s]\s*\d{2})?(?:\s*([AaPp])\.?\s*[Mm]\b)?"#
        let yearFirst = #"(20\d{2})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?"# + time
        let yearLast = #"(?<!\d)(\d{1,2})\s*[-/.]\s*(\d{1,2})\s*[-/.]\s*(20\d{2})"# + time
        // Group numbers of year, first date part, second date part.
        for (pattern, order) in [(yearFirst, (1, 2, 3)), (yearLast, (3, 1, 2))] {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { continue }
            func part(_ i: Int) -> String? { Range(m.range(at: i), in: text).map { String(text[$0]) } }
            guard let y = part(order.0).flatMap(Int.init), var mo = part(order.1).flatMap(Int.init),
                  var d = part(order.2).flatMap(Int.init), var hh = part(4).flatMap(Int.init),
                  let mm = part(5).flatMap(Int.init) else { continue }
            // Month first in US recordings, unless the first number cannot be a month.
            if mo > 12, d <= 12 { swap(&mo, &d) }
            if let half = part(6)?.lowercased() {
                guard (1...12).contains(hh) else { continue }
                hh = hh % 12 + (half == "p" ? 12 : 0)
            }
            guard (1...12).contains(mo), (1...31).contains(d), (0...23).contains(hh), (0...59).contains(mm) else { continue }
            var c = DateComponents(year: y, month: mo, day: d, hour: hh, minute: mm)
            let calendar = Calendar(identifier: .gregorian)
            if let date = calendar.date(from: c) {
                c.weekday = calendar.component(.weekday, from: date)   // 1 = Sunday, as in CRSS
            }
            return c
        }
        return nil
    }

    /// "114km/h", "62 MPH" -> km/h.
    static func parseSpeed(_ text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3})\s*(km\s*/?\s*h|mph)"#, options: .caseInsensitive),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let numberRange = Range(m.range(at: 1), in: text), let unitRange = Range(m.range(at: 2), in: text),
              let value = Int(text[numberRange]), (1...250).contains(value) else { return nil }
        return text[unitRange].lowercased().hasPrefix("mph") ? Int((Double(value) * 1.609).rounded()) : value
    }

    // MARK: Statistics

    static func median(_ xs: [Double]) -> Double { percentile(xs, 0.5) }

    static func percentile(_ xs: [Double], _ p: Double) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        return s[min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))]
    }

    /// Distance from the median in robust standard deviations.
    static func robustZ(_ xs: [Double]) -> [Double] {
        let m = median(xs)
        let mad = median(xs.map { abs($0 - m) }) * 1.4826
        let spread = max(mad, 1e-6 + 0.02 * abs(m))
        return xs.map { ($0 - m) / spread }
    }
}
