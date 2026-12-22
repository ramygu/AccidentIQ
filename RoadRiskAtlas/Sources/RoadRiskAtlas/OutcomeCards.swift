import SwiftUI

// MARK: - Risk level

enum RiskLevel {
    case lower, typical, elevated, high

    init(ratio: Double) {
        switch ratio {
        case ..<0.8: self = .lower
        case ..<1.25: self = .typical
        case ..<1.75: self = .elevated
        default: self = .high
        }
    }

    var key: String {
        switch self {
        case .lower: return "risk.lower"
        case .typical: return "risk.typical"
        case .elevated: return "risk.elevated"
        case .high: return "risk.high"
        }
    }

    var color: Color {
        switch self {
        case .lower: return Theme.green
        case .typical: return Theme.cyan
        case .elevated: return Theme.amber
        case .high: return Theme.red
        }
    }
}

/// Shared motion for result values: the app's one short, non-bouncy curve (as CompareMotion).
enum ResultMotion {
    static let value = Animation.snappy(duration: 0.25)
}

// MARK: - Result card

/// The whole answer in one card: the serious-or-fatal gauge against the CRSS average, a
/// plain-language verdict, the triage decision, and the four injury levels.
struct ResultCard: View {
    let prediction: Prediction
    let base: Baselines
    let busy: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let order = ["Fatal", "Serious", "Minor", "Uninjured"]

    /// "خطير (Serious)" -> "خطير": the bilingual gloss is too long for compact labels.
    static func shortClassName(_ cls: String) -> String {
        let full = tr("class." + cls)
        guard let open = full.firstIndex(of: "(") else { return full }
        return full[..<open].trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        let severe = prediction.severeProbability
        let ratio = severe / max(base.severe, 1e-9)
        let level = RiskLevel(ratio: ratio)

        GlassCard(padding: 22, radius: Theme.Radius.hero, variant: .regular) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 26) {
                    SeverityGauge(value: severe, baseline: base.severe, color: level.color)
                        .frame(width: 150, height: 150)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Circle().fill(level.color).frame(width: 8, height: 8)
                            Text(tr("hero.verdict"))
                                .font(Theme.Typeface.caption)
                                .foregroundStyle(Theme.inkSecondary)
                            if busy { ProgressView().controlSize(.mini) }
                        }
                        Text(tr(level.key))
                            .font(.system(size: 26, weight: .bold))
                            .latinTracking(-0.4)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                        Text(String(format: tr("hero.ratio"), Fmt.number(ratio, digits: 2), Fmt.percent(base.severe, digits: 1)))
                            .font(Theme.Typeface.body)
                            .foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let decision = prediction.decision {
                            TriageChips(decision: decision)
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Hairline()

                InjuryLevelsGrid(prediction: prediction, base: base)
            }
            .animation(reduceMotion ? nil : ResultMotion.value, value: prediction.decision?.severeAlert)
        }
    }
}

/// The triage decision and, when it applies, the serious-injury alert.
struct TriageChips: View {
    let decision: TriageDecision

    var body: some View {
        FlowLayout(spacing: 8) {
            TriageChip(decision: decision)
            if decision.severeAlert {
                StatusChip(text: tr("triage.alert"), dot: Theme.red, icon: "exclamationmark.triangle.fill")
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
    }
}

/// The four injury levels as a 2 × 2 grid (severe outcomes on the first row), then what the
/// white tick on each bar means.
struct InjuryLevelsGrid: View {
    let prediction: Prediction
    let base: Baselines

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 18) {
                ForEach([0, 2], id: \.self) { start in
                    GridRow {
                        ForEach(ResultCard.order[start..<start + 2], id: \.self) { cls in
                            ClassProbabilityRow(
                                cls: cls,
                                probability: prediction.probability(cls),
                                baseline: base.of(cls),
                                isMostLikely: prediction.probabilityLabel == cls
                            )
                        }
                    }
                }
            }

            HStack(spacing: 7) {
                Capsule().fill(.white).frame(width: 2.5, height: 11)
                Text(tr("prob.baseline"))
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.inkTertiary)
            }
        }
    }
}

/// A small capsule: status dot, optional symbol, text.
struct StatusChip: View {
    let text: String
    var dot: Color? = nil
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
            }
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill(Theme.fill))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
    }
}

/// Selective injury triage: injured, uninjured, or no decision inside the uncertain band.
private struct TriageChip: View {
    let decision: TriageDecision

    private var color: Color {
        switch decision.triage {
        case "injured": return Theme.amber
        case "uninjured": return Theme.green
        default: return Color.white.opacity(0.55)
        }
    }

    var body: some View {
        StatusChip(
            text: "\(tr("triage." + decision.triage)) · \(String(format: tr("triage.detail"), Fmt.percent(decision.pInjury, digits: 0)))",
            dot: color
        )
        .help(tr("hero.alertNote"))
        .accessibilityLabel("\(tr("hero.alert")): \(tr("triage." + decision.triage))")
    }
}

/// One injury level as a compact cell: name and value, a bar with a white tick at the CRSS
/// average, and the average itself.
private struct ClassProbabilityRow: View {
    let cls: String
    let probability: Double
    let baseline: Double
    let isMostLikely: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Rare levels get a tighter scale so a 1% fatal probability and its tick stay visible.
    private var domain: Double {
        switch cls {
        case "Fatal": return max(0.06, min(1, max(probability, baseline) * 1.45))
        case "Serious": return max(0.25, min(1, max(probability, baseline) * 1.35))
        default: return 1
        }
    }

    var body: some View {
        let color = Theme.severity(cls)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(ResultCard.shortClassName(cls))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if isMostLikely {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary)
                        .help(tr("prob.predictedTag"))
                }
                Spacer(minLength: 6)
                Text(Fmt.percent(probability, digits: probability < 0.1 ? 1 : 0))
                    .font(Theme.Typeface.metric(17, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: probability))
                    .animation(reduceMotion ? nil : ResultMotion.value, value: probability)
            }

            GeometryReader { g in
                let fill = min(1, max(0, probability / domain))
                let tick = min(1, max(0, baseline / domain))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(color)
                        .frame(width: max(6, g.size.width * fill))
                    Capsule()
                        .fill(.white)
                        .frame(width: 2.5, height: 12)
                        .offset(x: max(1, min(g.size.width - 3, g.size.width * tick - 1.25)))
                }
                .frame(height: 6)
                .frame(maxHeight: .infinity)
                .animation(reduceMotion ? nil : ResultMotion.value, value: fill)
            }
            .frame(height: 12)
            .environment(\.layoutDirection, .leftToRight)

            Text("\(tr("prob.avg")) \(Fmt.percent(baseline, digits: baseline < 0.1 ? 1 : 0))")
                .font(Theme.Typeface.metric(10.5, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ResultCard.shortClassName(cls))
        .accessibilityValue(Fmt.percent(probability, digits: 1))
    }
}

// MARK: - Gauge

/// 270° arc gauge: value arc in the risk colour, a white tick at the CRSS average.
struct SeverityGauge: View {
    let value: Double
    let baseline: Double
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let domain = 0.8
    private static let sweep = 0.75
    private static let start = 135.0

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let line: CGFloat = 13
            let radius = side / 2 - line / 2
            let progress = min(1, max(0.015, value / Self.domain))
            let baseAngle = Angle.degrees(Self.start + 360 * Self.sweep * min(1, baseline / Self.domain))

            ZStack {
                Circle()
                    .trim(from: 0, to: Self.sweep)
                    .stroke(Color.white.opacity(0.09), style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(Self.start))
                Circle()
                    .trim(from: 0, to: Self.sweep * progress)
                    .stroke(
                        AngularGradient(colors: [color.opacity(0.55), color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * Self.sweep * progress)),
                        style: StrokeStyle(lineWidth: line, lineCap: .round)
                    )
                    .rotationEffect(.degrees(Self.start))
                    .animation(reduceMotion ? nil : ResultMotion.value, value: progress)

                Capsule()
                    .fill(Color.white)
                    .frame(width: 3, height: line + 7)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .rotationEffect(baseAngle + .degrees(90))
                    .offset(x: radius * CGFloat(cos(baseAngle.radians)), y: radius * CGFloat(sin(baseAngle.radians)))

                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(Fmt.number(value * 100, digits: value < 0.1 ? 1 : 0))
                            .font(Theme.Typeface.metric(42, weight: .semibold))
                            .latinTracking(-1.2)
                            .contentTransition(.numericText(value: value))
                            .animation(reduceMotion ? nil : ResultMotion.value, value: value)
                        Text("%")
                            .font(Theme.Typeface.metric(19, weight: .semibold))
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    .foregroundStyle(Theme.ink)
                    Text(tr("hero.severeShort"))
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.inkSecondary)
                }
                .offset(y: -4)

                Text("\(tr("gauge.avg")) \(Fmt.percent(baseline, digits: 1))")
                    .font(Theme.Typeface.metric(10.5, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
                    .offset(y: side / 2 - 10)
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
