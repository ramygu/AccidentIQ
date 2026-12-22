import Foundation

/// The motion timeline of a clip and the moment that looks most like an impact.
///
/// An impact shows up as a jerk of the camera (its own vehicle is hit), a sudden loss of the
/// camera's forward motion (hard stop), fast object motion that ends abruptly (a vehicle stopped by
/// what it hit), or a burst of fast motion (debris, a vehicle thrown aside). Each signal is scaled
/// by its own 90th percentile, but never below a floor, so a quiet clip does not invent an impact.
struct MotionTrack {
    let flows: [VideoAnalyzer.FlowStats?]
    let times: [Double]
    let isCut: [Bool]
    let jerk: [Double]
    let stop: [Double]
    let burst: [Double]
    let brake: [Double]
    let flash: [Double]
    let score: [Double]
    /// The impact: the detector's, or the step nearest a marked time.
    let impactIndex: Int?
    /// Where the detector itself found the impact.
    let detectedIndex: Int?
    let impactMarked: Bool
    let prominence: Double
    /// Filmed from a vehicle (a dashcam), even one that stops after the crash.
    let cameraMoving: Bool
    /// The camera moves forward for most of the clip; this picks the impact weights.
    let steadyForward: Bool
    let cameraHit: Bool
    /// Camera speed and object speed per step, for the cues.
    let cameraSpeed: [Double]
    let objectSpeed: [Double]
    /// Other impact-like moments well apart from the main one (a pile-up).
    let secondaryImpacts: Int

    static let movingCamera = 0.4
    static let forwardShare = 0.25
    static let minProminence = 2.4
    /// Typical distance from the centre, to turn the spread into a speed.
    static let spreadRadius = 0.3

    var impactTime: Double? { impactIndex.map { times[$0] } }
    var detectedTime: Double? { detectedIndex.map { times[$0] } }
    /// How clearly the detector found its own impact.
    var confidence: Double { detectedIndex == nil ? 0 : min(1, max(0, (prominence - 1.8) / 4)) }

    /// `marked` is an impact time found by reviewing the clip; the detector still runs, for comparison.
    init(frames: [VideoAnalyzer.Frame], flows: [VideoAnalyzer.FlowStats?], marked: Double? = nil,
         fixedCamera: Bool = false) {
        self.flows = flows
        let n = flows.count
        times = (0..<n).map { flows[$0]?.time ?? (frames[$0].time + frames[$0 + 1].time) / 2 }
        isCut = flows.map { $0 == nil }
        let valid = flows.compactMap { $0 }
        let dt = valid.isEmpty ? 0.08 : VideoAnalyzer.median(valid.map(\.dt))
        let k = max(2, Int((0.35 / dt).rounded()))
        let wide = max(k, Int((2 / dt).rounded()))

        func filled(_ value: (VideoAnalyzer.FlowStats) -> Double) -> [Double] {
            var out = [Double](repeating: 0, count: n)
            var last = valid.first.map(value) ?? 0
            for i in 0..<n {
                if let f = flows[i] { last = value(f) }
                out[i] = last
            }
            return out
        }
        // The impact weights follow whether the camera moves for most of the clip. A dashcam whose
        // car stops after the crash films like a fixed camera for most of it, so the label asks
        // only that the scene streams forward for a good share of the clip (dashcams 36-90% on the
        // examples, fixed crash-test cameras 7-12%).
        let outward = valid.map(\.outward)
        // Traffic coming toward a fixed camera also streams outward, so a known fixed camera wins.
        steadyForward = !fixedCamera && VideoAnalyzer.median(outward) > Self.movingCamera
        let forwardShare = outward.isEmpty ? 0 : Double(outward.filter { $0 > 0.5 }.count) / Double(outward.count)
        cameraMoving = !fixedCamera && (steadyForward || forwardShare > Self.forwardShare)
        // Forward motion of the camera: how fast the scene streams outward.
        let camera = filled { max(0, $0.outward) * $0.movingSpeed + $0.globalSpeed }
        let object = filled(\.objectSpeed)
        let peak = filled(\.objectPeak)
        let change = (0..<n).map { VideoAnalyzer.change(frames[$0], frames[$0 + 1]) }
        cameraSpeed = camera
        objectSpeed = object

        var jerk = [Double](repeating: 0, count: n)
        var stop = jerk, burst = jerk, brake = jerk, flash = jerk
        for i in 0..<n {
            if i > 0, i < n - 1, let a = flows[i - 1], let b = flows[i], let c = flows[i + 1] {
                let d = a.global - 2 * b.global + c.global
                jerk[i] = (d.x * d.x + d.y * d.y).squareRoot()
            }
            let before = max(0, i - k)...i
            let after = min(n, i + 1)..<min(n, i + 1 + k)
            if !after.isEmpty {
                let afterObject = object[after].reduce(0, +) / Double(after.count)
                stop[i] = max(0, (object[before].max() ?? 0) - 1.5 * afterObject)
                let afterCamera = camera[after].reduce(0, +) / Double(after.count)
                let beforeCamera = camera[before].reduce(0, +) / Double(before.count)
                brake[i] = max(0, beforeCamera - 1.5 * afterCamera)
            }
            let range = max(0, i - wide)..<min(n, i + wide + 1)
            burst[i] = max(0, peak[i] - 2 * VideoAnalyzer.median(Array(peak[range])))
            // A sudden change of the picture counts only with real motion: fades and flicker do not.
            if peak[i] > 0.1 {
                flash[i] = max(0, change[i] - 2 * VideoAnalyzer.median(Array(change[range])))
            }
        }
        // No signal across a change of camera angle.
        for i in 0..<n where isCut[i] {
            for j in max(0, i - 2)...min(n - 1, i + 2) { jerk[j] = 0; stop[j] = 0; burst[j] = 0; brake[j] = 0; flash[j] = 0 }
        }
        self.jerk = jerk; self.stop = stop; self.burst = burst; self.brake = brake; self.flash = flash

        let nj = Self.scaled(jerk, floor: 0.02), ns = Self.scaled(stop, floor: 0.25)
        let nb = Self.scaled(burst, floor: 0.2), nr = Self.scaled(brake, floor: 0.03)
        let nf = Self.scaled(flash, floor: 0.02)
        // Weights: jerk, stop, burst, brake, flash.
        let w: [Double] = steadyForward ? [0.3, 0.1, 0.2, 0.2, 0.2] : [0.1, 0.4, 0.3, 0, 0.2]
        var raw = (0..<n).map { w[0] * nj[$0] + w[1] * ns[$0] + w[2] * nb[$0] + w[3] * nr[$0] + w[4] * nf[$0] }
        raw = (0..<n).map { i in (raw[max(0, i - 1)] + 2 * raw[i] + raw[min(n - 1, i + 1)]) / 4 }
        score = raw

        let base = max(VideoAnalyzer.percentile(raw, 0.75), 0.05)
        let best = raw.indices.max { raw[$0] < raw[$1] }
        prominence = best.map { raw[$0] / base } ?? 0
        let detected = prominence >= Self.minProminence && (best.map { raw[$0] >= 0.12 } ?? false) ? best : nil
        detectedIndex = detected
        impactMarked = marked != nil && n > 0
        let times = self.times
        impactIndex = marked.flatMap { t in times.indices.min { abs(times[$0] - t) < abs(times[$1] - t) } } ?? detected
        cameraHit = cameraMoving && (impactIndex.map { nj[$0] >= 1.5 || nr[$0] >= 1.5 } ?? false)

        // Count separate peaks of at least 60% of the main one, 0.8 s or more apart.
        // A marked impact is not a peak of the score, so nothing is measured against it.
        var peaks = 0
        if let main = detected, !impactMarked {
            let gap = Int((0.8 / dt).rounded())
            var i = 0
            while i < n {
                let local = raw[max(0, i - gap)..<min(n, i + gap + 1)].max() ?? 0
                if i - main > gap, raw[i] >= 0.6 * raw[main], raw[i] >= local {
                    peaks += 1
                    i += gap
                } else { i += 1 }
            }
        }
        secondaryImpacts = peaks
    }

    /// A signal over its 90th percentile, but over no less than `floor`, capped at 12.
    static func scaled(_ xs: [Double], floor: Double) -> [Double] {
        let s = max(VideoAnalyzer.percentile(xs.filter { $0 > 0 }, 0.9), floor)
        return xs.map { min($0 / s, 12) }
    }

    /// The flows just before the impact (or the middle of the clip when none was found).
    func window(before seconds: Double = 1.2, gap: Double = 0.1) -> [VideoAnalyzer.FlowStats] {
        let t = impactTime ?? (times.last ?? 0) / 2
        return flows.compactMap { $0 }.filter { $0.time >= t - seconds && $0.time <= t - gap }
    }
}

/// Turns motion, scene labels and an on-screen timestamp into model inputs and risk cues.
struct Inference {
    let frames: [VideoAnalyzer.Frame]
    let motion: MotionTrack
    let labels: [String: Double]
    let overlay: VideoAnalyzer.Overlay

    private func label(_ names: String...) -> Double { names.map { labels[$0] ?? 0 }.max() ?? 0 }

    var car: Double { label("car", "automobile", "sportscar", "police_car") }
    var heavy: Double { label("truck", "semi_truck", "firetruck", "bus") }
    var twoWheeler: Double { label("motorcycle", "bicycle") }

    func findings(duration: Double) -> VideoFindings {
        var est: [String: VideoFindings.Estimate] = [:]
        func set(_ feature: String, _ code: String, _ confidence: Double, _ evidence: String) {
            est[feature] = .init(code: code, confidence: min(0.95, max(0.05, confidence)), evidence: evidence)
        }

        conditions(set)
        place(set)
        crash(set)
        if let stamp = overlay.stamp, let hour = stamp.hour {
            set("hour", String(hour), 0.9, "video.ev.stamp")
            if let weekday = stamp.weekday { set("day_of_week", String(weekday), 0.9, "video.ev.stamp") }
        }

        let samples = zip(motion.times, zip(motion.score, motion.isCut)).map {
            VideoFindings.Sample(time: $0, score: $1.0, isCut: $1.1)
        }
        return VideoFindings(duration: duration, samples: samples, impactTime: motion.impactTime,
                             impactConfidence: motion.confidence, detectedImpactTime: motion.detectedTime,
                             impactMarked: motion.impactMarked, cameraMoving: motion.cameraMoving,
                             cameraVehicleHit: motion.cameraHit, estimates: est, cues: cues(),
                             overlaySpeedKmh: overlay.speedKmh, labels: labels)
    }

    // MARK: Light and weather

    private func conditions(_ set: (String, String, Double, String) -> Void) {
        let t = motion.impactTime ?? duration / 2
        let near = frames.filter { abs($0.time - t) <= 2 }
        let pool = near.isEmpty ? frames : near
        let luma = pool.map(\.luma).reduce(0, +) / Double(pool.count)
        let highlight = pool.map(\.highlight).reduce(0, +) / Double(pool.count)
        let night = label("night_sky")
        // Security cameras switch to infrared at night, which looks bright and grey: a clock on
        // the picture that reads late at night outweighs the brightness.
        let nightClock = overlay.stamp?.hour.map { $0 >= 22 || $0 <= 4 } ?? false
        func daylight(_ confidence: Double) {
            if nightClock { set("light", "dark_lit", 0.5, "video.ev.stampNight") }
            else { set("light", "daylight", confidence, "video.ev.light") }
        }

        if luma >= 0.30 && night < 0.3 {
            daylight(0.6 + (luma - 0.30) * 2)
        } else if luma >= 0.18 {
            if label("sunset_sunrise") >= 0.2 { set("light", "dawn_dusk", 0.55, "video.ev.light") }
            else if night >= 0.3 { set("light", "dark_lit", 0.5, "video.ev.light") }
            else { daylight(0.45) }
        } else {
            set("light", highlight > 0.004 ? "dark_lit" : "dark_unlit", 0.6, "video.ev.light")
        }

        let skySat = pool.map(\.skySaturation).reduce(0, +) / Double(pool.count)
        let skyLuma = pool.map(\.skyLuma).reduce(0, +) / Double(pool.count)
        if label("snow") >= 0.3 {
            set("weather", "snow_sleet", label("snow"), "video.ev.snow")
            set("surface", "snow_ice", label("snow") * 0.85, "video.ev.snow")
        } else if label("haze") >= 0.35 {
            set("weather", "fog", label("haze") * 0.7, "video.ev.haze")
        } else if label("umbrella") >= 0.3 {
            set("weather", "rain", 0.45, "video.ev.umbrella")
        } else if label("blue_sky") >= 0.25 || (skySat > 0.22 && skyLuma > 0.45) {
            set("weather", "clear", 0.7, "video.ev.sky")
        } else if label("cloudy") >= 0.25 || (skySat < 0.12 && skyLuma > 0.5) {
            set("weather", "cloudy", 0.55, "video.ev.sky")
        }
    }

    private var duration: Double { frames.last?.time ?? 0 }

    // MARK: Road

    private var urbanScore: Double {
        max(label("building", "cityscape", "crosswalk", "traffic_light"), label("street") * 0.8)
    }

    private var highwayLike: Bool {
        motion.cameraMoving && urbanScore < 0.25 && VideoAnalyzer.median(motion.cameraSpeed) > 0.08
    }

    private func place(_ set: (String, String, Double, String) -> Void) {
        let urban = urbanScore
        let rural = label("tree", "grass", "forest", "mountain", "farm", "desert") * (urban < 0.2 ? 1 : 0.5)
        if urban >= 0.25, urban >= rural {
            set("urbanicity", "urban", min(0.85, urban), "video.ev.urban")
        } else if rural >= 0.3 {
            set("urbanicity", "rural", min(0.7, rural), "video.ev.rural")
        }
        if label("crosswalk", "traffic_light") >= 0.3 {
            set("junction", "intersection", 0.55, "video.ev.junction")
            set("speed_limit", "35", 0.35, "video.ev.city")
        } else if highwayLike {
            set("junction", "non_junction", 0.45, "video.ev.highway")
            set("trafficway", "divided", 0.45, "video.ev.highway")
            set("speed_limit", "65", 0.4, "video.ev.highway")
        } else if urban >= 0.25 {
            set("speed_limit", "35", 0.3, "video.ev.city")
        }
    }

    // MARK: The crash itself

    private func crash(_ set: (String, String, Double, String) -> Void) {
        let window = motion.window()
        let objectSpeed = window.isEmpty ? 0 : window.map(\.objectSpeed).reduce(0, +) / Double(window.count)
        let weight = window.map(\.objectSpeed).reduce(0, +)
        let lateral = weight > 0 ? zip(window.map(\.lateralShare), window.map(\.objectSpeed)).map(*).reduce(0, +) / weight : 0.5
        let sideways = lateral > 0.68 && objectSpeed > 0.25

        var collision: (String, Double, String)?
        if motion.impactIndex == nil {
            collision = nil
        } else if motion.cameraMoving {
            if sideways {
                collision = ("angle", 0.4, "video.ev.sideways")
            } else if motion.cameraHit {
                collision = max(car, heavy) >= 0.3 ? ("rear_end", 0.5, "video.ev.ahead") : ("fixed_object", 0.35, "video.ev.jolt")
                set("impact_point", "front", 0.55, "video.ev.jolt")
            } else if !motion.steadyForward {
                // The car was slow or stopped for most of the clip, so the motion of others reads
                // as from a fixed camera: two streams meeting are read as such.
                let crossing = modes(window)
                collision = crossing.0 == "angle" || crossing.0 == "head_on" ? crossing : ("rear_end", 0.3, "video.ev.ahead")
            } else {
                collision = ("rear_end", 0.3, "video.ev.ahead")
            }
        } else {
            collision = modes(window)
        }
        if let collision {
            set("collision_type", collision.0, collision.1, collision.2)
            if collision.0 == "fixed_object" {
                set("counterpart", "none", 0.4, collision.2)
                set("vehicles_involved", "1", 0.4, collision.2)
            }
        }
        if motion.secondaryImpacts > 0, collision != nil {
            set("vehicles_involved", "3_plus", 0.45, "video.ev.pileup")
        } else if let code = collision?.0, code != "fixed_object" {
            set("vehicles_involved", "2", 0.4, "video.ev.twoMovers")
        }
        if collision?.0 != "fixed_object" {
            if heavy >= 0.35 { set("counterpart", "heavy", heavy, "video.ev.labels") }
            else if twoWheeler >= 0.35 { set("counterpart", "motorcycle", twoWheeler, "video.ev.labels") }
            else if car >= 0.3 { set("counterpart", "car", car * 0.8, "video.ev.labels") }
        }
        if !motion.cameraMoving, label("motorcycle") >= 0.45 {
            set("road_user", "motorcycle", label("motorcycle") * 0.8, "video.ev.labels")
        }
    }

    /// From a fixed camera: two streams of motion meeting head on, at an angle, or one mover alone.
    private func modes(_ window: [VideoAnalyzer.FlowStats]) -> (String, Double, String) {
        var bins = [Double](repeating: 0, count: 8)
        for f in window { for i in 0..<8 { bins[i] += f.directions[i] } }
        guard let top = bins.indices.max(by: { bins[$0] < bins[$1] }), bins[top] > 0 else {
            return ("fixed_object", 0.3, "video.ev.oneMover")
        }
        let second = bins.indices
            .filter { let d = abs($0 - top) % 8; return min(d, 8 - d) >= 2 && bins[$0] >= 0.35 * bins[top] }
            .max { bins[$0] < bins[$1] }
        guard let second else { return ("fixed_object", 0.35, "video.ev.oneMover") }
        let d = abs(second - top) % 8
        return min(d, 8 - d) == 4 ? ("head_on", 0.5, "video.ev.opposite") : ("angle", 0.45, "video.ev.crossing")
    }

    // MARK: Cues

    private func cues() -> [VideoFindings.Cue] {
        var out: [VideoFindings.Cue] = []
        func add(_ id: String, _ strength: Double) { out.append(.init(id: id, strength: min(1, max(0, strength)))) }
        let window = motion.window()

        if motion.impactIndex != nil, !window.isEmpty {
            let speeds = window.map { motion.cameraMoving ? max(0, $0.outward) * $0.movingSpeed + $0.globalSpeed : $0.objectSpeed }
            let mean = speeds.reduce(0, +) / Double(speeds.count)
            let fast = motion.cameraMoving ? 0.18 : 0.55
            if mean > fast { add("speed", mean / (2 * fast)) }
            if motion.cameraMoving, let first = speeds.first, let last = speeds.last, first > 0.05, (first - last) / first > 0.35 {
                add("braking", (first - last) / first)
            }
            let weight = window.map(\.objectSpeed).reduce(0, +)
            let lateral = weight > 0 ? zip(window.map(\.lateralShare), window.map(\.objectSpeed)).map(*).reduce(0, +) / weight : 0
            if motion.cameraMoving, lateral > 0.68, window.map(\.objectSpeed).max() ?? 0 > 0.25 { add("cutIn", lateral) }
        }
        if motion.secondaryImpacts > 0 { add("pileup", 0.5 + 0.2 * Double(motion.secondaryImpacts)) }
        if let kmh = overlay.speedKmh, kmh >= 90 { add("overlaySpeed", Double(kmh) / 140) }
        return out.sorted { $0.strength > $1.strength }
    }
}
