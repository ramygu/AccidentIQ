import Charts
import SwiftUI

/// How impact-like each moment of the clip is, with the impact and the playhead marked.
/// Clicking or dragging on the chart moves the video there.
struct MotionTimeline: View {
    let findings: VideoFindings
    @ObservedObject var playhead: Playhead
    var height: CGFloat = Self.height
    let seek: (Double) -> Void

    static let height: CGFloat = 74

    @State private var hoverTime: Double?

    var body: some View {
        let top = max(findings.samples.map(\.score).max() ?? 1, 0.1) * 1.18
        let span = max(findings.samples.last?.time ?? findings.duration, 0.5)
        let impactScore = findings.impactTime.flatMap { t in
            findings.samples.min { abs($0.time - t) < abs($1.time - t) }?.score
        }

        Chart {
            ForEach(findings.samples) { sample in
                AreaMark(x: .value("t", sample.time), y: .value("score", sample.score))
                    .foregroundStyle(LinearGradient(colors: [Theme.amber.opacity(0.30), Theme.amber.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("t", sample.time), y: .value("score", sample.score))
                    .foregroundStyle(Theme.amber)
                    .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round))
                    .interpolationMethod(.catmullRom)
            }
            // Where the detector put it, when the impact was marked on review instead.
            if findings.impactMarked, let guess = findings.detectedImpactTime,
               abs(guess - (findings.impactTime ?? guess)) > 0.2 {
                RuleMark(x: .value("detector", guess))
                    .foregroundStyle(Color.white.opacity(0.32))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            if let t = findings.impactTime, let impactScore {
                RuleMark(x: .value("impact", t))
                    .foregroundStyle(Theme.red.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                PointMark(x: .value("impact", t), y: .value("score", impactScore))
                    .symbolSize(140)
                    .foregroundStyle(Theme.red.opacity(0.35))
                PointMark(x: .value("impact", t), y: .value("score", impactScore))
                    .symbolSize(30)
                    .foregroundStyle(.white)
            }
            if let hoverTime {
                RuleMark(x: .value("hover", min(max(0, hoverTime), span)))
                    .foregroundStyle(Color.white.opacity(0.28))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            RuleMark(x: .value("now", min(playhead.time, span)))
                .foregroundStyle(Color.white.opacity(0.88))
                .lineStyle(StrokeStyle(lineWidth: 1.25))
        }
        .chartXScale(domain: 0...span)
        .chartYScale(domain: 0...top)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: span > 30 ? 10 : (span > 12 ? 5 : 2))) { value in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel {
                    // No label where the clip ends too soon after the tick to fit it.
                    if let v = value.as(Double.self), v < span * 0.94 {
                        Text(verbatim: String(format: tr("video.seconds"), "\(Int(v.rounded()))"))
                            .font(Theme.Typeface.metric(10, weight: .medium))
                    }
                }
                .foregroundStyle(Theme.inkTertiary)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard let plot = proxy.plotFrame else { return }
                        switch phase {
                        case .active(let loc):
                            let x = loc.x - geo[plot].origin.x
                            if let t: Double = proxy.value(atX: x), t >= 0, t <= span {
                                hoverTime = t
                            } else {
                                hoverTime = nil
                            }
                        case .ended:
                            hoverTime = nil
                        }
                    }
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        guard let plot = proxy.plotFrame else { return }
                        let x = drag.location.x - geo[plot].origin.x
                        if let t: Double = proxy.value(atX: x) {
                            let clamped = min(max(0, t), span)
                            hoverTime = clamped
                            seek(clamped)
                        }
                    }.onEnded { _ in
                        hoverTime = nil
                    })
            }
        }
        .frame(height: height)
        // Time runs left to right in both languages, as on the video's own scrubber.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement()
        .accessibilityLabel(tr("video.timeline"))
        .accessibilityValue(findings.impactTime.map { String(format: tr("video.impact.at"), Self.clock($0)) }
                            ?? tr("video.impact.none"))
    }

    /// "6.2 s", isolated so it keeps its order inside Arabic text.
    static func clock(_ seconds: Double) -> String {
        String(format: tr("video.seconds"), ltrIsolated(String(format: "%.1f", seconds)))
    }
}

/// Header row inside the Motion Activity tray: impact readout, confidence/review details,
/// camera type, and a clean trailing Replay Impact pill.
struct ImpactSummary: View {
    let findings: VideoFindings
    /// What is known about the crash; a second jolt is only named when several vehicles were in it.
    let vehicles: String?
    /// Known for the bundled clips; otherwise read from the motion.
    let camera: VideoExample.Camera?
    let replay: () -> Void

    /// What the motion showed just before and after. The printed speed has its own card.
    private static let namedCues: Set<String> = ["braking", "cutIn", "pileup"]

    private var namedCues: [VideoFindings.Cue] {
        findings.cues.filter { Self.namedCues.contains($0.id) && ($0.id != "pileup" || vehicles == "3_plus") }
    }

    private var confidenceKey: String {
        switch findings.impactConfidence {
        case 0.66...: return "video.conf.high"
        case 0.33...: return "video.conf.medium"
        default: return "video.conf.low"
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            FlowLayout(spacing: 8) {
                if let t = findings.impactTime {
                    ImpactFact(text: String(format: tr("video.impact.at"), MotionTimeline.clock(t)),
                               icon: "burst.fill", dot: Theme.red, leads: true)
                    if findings.impactMarked {
                        ImpactFact(text: tr("video.impact.reviewed"), icon: "film.stack",
                                   help: tr("video.impact.reviewedDetail"))
                        ImpactFact(text: findings.detectedImpactTime.map {
                            String(format: tr("video.impact.detector"), MotionTimeline.clock($0))
                        } ?? tr("video.impact.detectorNone"), icon: "waveform.path.ecg")
                    } else {
                        ImpactFact(text: tr(confidenceKey), icon: "gauge.with.dots.needle.50percent")
                    }
                } else {
                    ImpactFact(text: tr("video.impact.none"), icon: "questionmark.circle", leads: true)
                }
                ForEach(namedCues) { cue in
                    ImpactFact(text: tr("cue.\(cue.id)"), icon: "exclamationmark.circle", help: tr("cue.\(cue.id).detail"))
                }
                ImpactFact(text: tr("video.camera." + (camera?.rawValue ?? (findings.cameraMoving ? "moving" : "fixed"))),
                           icon: "video.fill")
                if findings.duration > VideoAnalyzer.maxSeconds {
                    ImpactFact(text: tr("video.longNote"), icon: "scissors")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if findings.impactTime != nil {
                Button(action: replay) {
                    Label(tr("video.replay"), systemImage: "gobackward")
                }
                .nativeGlassButton()
                .controlSize(.small)
                .fixedSize()
            }
        }
    }
}

/// One fact about the impact: a symbol and a short text, the leading one brighter.
private struct ImpactFact: View {
    let text: String
    let icon: String
    var dot: Color? = nil
    var leads = false
    var help: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let dot {
                Circle().fill(dot).frame(width: 6, height: 6)
            }
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(leads ? Theme.ink : Theme.inkTertiary)
            Text(text)
                .font(.system(size: 11, weight: leads ? .semibold : .medium))
                .foregroundStyle(leads ? Theme.ink : Theme.inkSecondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
        .help(help ?? "")
    }
}
