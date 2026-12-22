import SwiftUI

/// The model's answer right under the clip, so the first screen tells the whole story: the chance
/// of a serious or fatal injury, the risk level against the US average, the factors that raise
/// that chance most, and, for a real case, what the police reported.
struct ClipVerdict: View {
    let prediction: Prediction
    let base: Baselines
    let outcome: VideoExample.Outcome?
    let busy: Bool

    private static let maxDrivers = 3
    /// Effects under half a percentage point are noise next to the ones shown.
    private static let minPoints = 0.5

    /// The factors that push hardest the way the verdict goes: what raises a typical or higher
    /// chance, what lowers one that is below typical.
    private func topDrivers(lowering: Bool) -> [RiskDrivers.Driver] {
        let sign = lowering ? -1.0 : 1.0
        return (prediction.riskDrivers?.drivers ?? [])
            .filter { sign * $0.effectSevere * 100 >= Self.minPoints }
            .sorted { sign * $0.effectSevere > sign * $1.effectSevere }
            .prefix(Self.maxDrivers)
            .map { $0 }
    }

    var body: some View {
        let severe = prediction.severeProbability
        let ratio = severe / max(base.severe, 1e-9)
        let level = RiskLevel(ratio: ratio)
        let lowering = level == .lower
        let drivers = topDrivers(lowering: lowering)

        GlassCard(padding: 18, radius: Theme.Radius.card, variant: .regular) {
            HStack(alignment: .center, spacing: 18) {
                VerdictRing(value: severe, baseline: base.severe, color: level.color)
                    .frame(width: 76, height: 76)

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(tr(level.key))
                                .font(.system(size: 17, weight: .bold))
                                .latinTracking(-0.2)
                                .foregroundStyle(Theme.ink)
                                .contentTransition(.opacity)
                            if busy { ProgressView().controlSize(.mini) }
                        }
                        Text(String(format: tr("video.verdict.ratio"),
                                    ltrIsolated("×" + Fmt.number(ratio, digits: 1)),
                                    ltrIsolated(Fmt.percent(base.severe, digits: 1))))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !drivers.isEmpty {
                        FlowLayout(spacing: 6) {
                            Text(tr(lowering ? "video.verdict.loweredBy" : "video.verdict.raisedBy"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.inkTertiary)
                                .padding(.vertical, 4.5)
                            ForEach(drivers) { DriverChip(driver: $0) }
                        }
                    }
                    if let outcome {
                        ReportedOutcome(outcome: outcome)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The row that stands in for the verdict while the model works.
struct ClipVerdictPending: View {
    var body: some View {
        GlassCard(padding: 18, radius: Theme.Radius.card, variant: .regular) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(tr("video.verdict.waiting"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
        }
    }
}

/// A small version of the Predict gauge: the same 270° arc, scale and white tick at the average.
private struct VerdictRing: View {
    let value: Double
    let baseline: Double
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let domain = 0.8
    private static let sweep = 0.75
    private static let start = 135.0
    private static let line: CGFloat = 7

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = side / 2 - Self.line / 2
            let progress = min(1, max(0.02, value / Self.domain))
            let tick = Angle.degrees(Self.start + 360 * Self.sweep * min(1, baseline / Self.domain))

            ZStack {
                Circle()
                    .trim(from: 0, to: Self.sweep)
                    .stroke(Color.white.opacity(0.09), style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                    .rotationEffect(.degrees(Self.start))
                Circle()
                    .trim(from: 0, to: Self.sweep * progress)
                    .stroke(color, style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                    .rotationEffect(.degrees(Self.start))
                    .animation(reduceMotion ? nil : ResultMotion.value, value: progress)
                Capsule()
                    .fill(Color.white)
                    .frame(width: 2.5, height: Self.line + 5)
                    .rotationEffect(tick + .degrees(90))
                    .offset(x: radius * CGFloat(cos(tick.radians)), y: radius * CGFloat(sin(tick.radians)))
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(Fmt.number(value * 100, digits: value < 0.1 ? 1 : 0))
                        .font(Theme.Typeface.metric(21, weight: .semibold))
                        .latinTracking(-0.6)
                        .contentTransition(.numericText(value: value))
                        .animation(reduceMotion ? nil : ResultMotion.value, value: value)
                    Text("%")
                        .font(Theme.Typeface.metric(11, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary)
                }
                .foregroundStyle(Theme.ink)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("hero.severeShort"))
        .accessibilityValue(Fmt.percent(value, digits: 1))
    }
}

/// One factor that raises the chance, with its effect in percentage points.
private struct DriverChip: View {
    let driver: RiskDrivers.Driver

    private var raises: Bool { driver.effectSevere >= 0 }

    /// "+39" or "−2.4": whole points from ten up, one decimal below.
    private var points: String {
        let value = abs(driver.effectSevere * 100)
        return ltrIsolated((raises ? "+" : "−") + Fmt.number(value, digits: value >= 10 ? 0 : 1))
    }

    var body: some View {
        HStack(spacing: 5.5) {
            Image(systemName: RiskDriversCard.icon(driver.group))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
            Text(tr("driver." + driver.group))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.ink.opacity(0.9))
            Text(String(format: tr("video.verdict.pts"), points))
                .font(Theme.Typeface.metric(11, weight: .bold))
                .foregroundStyle(raises ? Theme.red : Theme.green)
        }
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(Color.white.opacity(0.075)))
        .help(String(format: tr(raises ? "video.verdict.driverHelp" : "video.verdict.driverHelpLowers"),
                     ltrIsolated(Fmt.number(abs(driver.effectSevere * 100), digits: 1))))
    }
}

/// What was reported to have happened to the person, beside the model's estimate.
private struct ReportedOutcome: View {
    let outcome: VideoExample.Outcome

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(outcome.color)
                .frame(width: 6.5, height: 6.5)
            Image(systemName: "cross.case")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
            Text(tr("video.outcome.reported.\(outcome.rawValue)"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.ink)
        }
        .padding(.top, 1)
    }
}
