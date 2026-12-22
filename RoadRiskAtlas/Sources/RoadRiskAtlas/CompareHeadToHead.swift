import SwiftUI

// MARK: - Hero
//
// One Liquid Glass lens with the two countries facing each other: each side has its country
// picker and its rate as a large figure, the ratio and the swap button sit between them, and
// below a hairline the plain-language verdict and both rates on the globe's colour scale.

struct CompareHero: View {
    @EnvironmentObject var app: AppState
    let comparison: CountryComparison

    /// Width of the middle column that holds the ratio and the swap button.
    static let middleWidth: CGFloat = 132

    var body: some View {
        let cmp = comparison
        GlassCard(padding: 26, radius: Theme.Radius.hero, variant: .regular) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 0) {
                    CountrySide(country: cmp.a, side: .a, comparison: cmp)
                    RatioColumn(comparison: cmp) { app.swapCompared() }
                        .frame(width: Self.middleWidth)
                    CountrySide(country: cmp.b, side: .b, comparison: cmp)
                }
                Hairline()
                VStack(alignment: .leading, spacing: 18) {
                    Text(Self.verdict(cmp))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    WorldScaleBar(comparison: cmp)
                }
            }
        }
    }

    static func verdict(_ cmp: CountryComparison) -> String {
        guard let r = cmp.rateRatio else { return tr("compare.verdict.noData") }
        let a = cmp.a.localizedName, b = cmp.b.localizedName
        switch r.side {
        case .even:
            return String(format: tr("compare.verdict.even"), a, b)
        case .a:
            return String(format: tr("compare.verdict.higher"), a, Fmt.number(r.ratio, digits: 1), b)
        case .b:
            return String(format: tr("compare.verdict.higher"), b, Fmt.number(r.ratio, digits: 1), a)
        }
    }
}

// MARK: - One side

/// A country's picker over its rate. The first country reads from the leading edge, the
/// second from the trailing edge, so the two figures face each other across the ratio.
private struct CountrySide: View {
    @EnvironmentObject var app: AppState
    let country: Country
    let side: CompareSide
    let comparison: CountryComparison

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isFirst = side == .a
        let align: HorizontalAlignment = isFirst ? .leading : .trailing
        let series = isFirst ? CompareSeries.a : CompareSeries.b
        let rate = comparison.rate(country)

        VStack(alignment: align, spacing: 20) {
            CountryChip(
                country: country,
                caption: tr(isFirst ? "compare.countryA" : "compare.countryB"),
                comparison: comparison
            ) { iso in
                app.setCompare(iso, side: side)
            }

            VStack(alignment: align, spacing: 4) {
                Text(rate.map { Fmt.number($0, digits: 1) } ?? "—")
                    .font(Theme.Typeface.metric(64, weight: .semibold))
                    .latinTracking(-1.8)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: rate ?? 0))
                    .animation(reduceMotion ? nil : CompareMotion.value, value: rate)
                HStack(spacing: 6) {
                    SeriesKey(tint: CompareSeries.tint(series), size: 8)
                    Text(tr("compare.unit"))
                        .font(Theme.Typeface.callout)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: align, vertical: .center))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Ratio

/// How many times one rate is the other, with the swap button beneath.
private struct RatioColumn: View {
    let comparison: CountryComparison
    let onSwap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ratioText: String {
        guard let r = comparison.rateRatio else { return "—" }
        return r.side == .even ? "≈1" : "×\(Fmt.number(r.ratio, digits: 1))"
    }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(ratioText)
                    .font(Theme.Typeface.metric(30, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .environment(\.layoutDirection, .leftToRight)
                    .contentTransition(.numericText(value: comparison.rateRatio?.ratio ?? 0))
                    .animation(reduceMotion ? nil : CompareMotion.value, value: ratioText)
                Text(tr("compare.lens.caption"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(tr("compare.lens.caption")) \(ratioText)")

            ControlGroupButton(icon: "arrow.left.arrow.right", help: tr("compare.swap"), action: onSwap)
                .background(Circle().fill(Color.white.opacity(0.07)))
        }
    }
}

// MARK: - World scale

/// Both rates and the world average on the globe's own rate scale: the same colour ramp and
/// the same (non-linear) positions as the map legend, so a country sits where its colour on
/// the globe says it does. Values that would overlap are eased apart. Numbers grow to the
/// right in both languages.
private struct WorldScaleBar: View {
    let comparison: CountryComparison

    private let scale = MetricScale(metric: .rate)
    private static let ticks: [Double] = [0, 10, 20, 30, 45]
    private static let markerSize: CGFloat = 14
    private static let rampHeight: CGFloat = 8
    private static let valueY: CGFloat = 9
    private static let lineY: CGFloat = 32
    private static let tickY: CGFloat = 54
    private static let worldY: CGFloat = 74
    /// Smallest distance between the centres of the two value labels.
    private static let labelGap: CGFloat = 46

    var body: some View {
        let a = comparison.rate(comparison.a)
        let b = comparison.rate(comparison.b)
        let world = comparison.worldRate

        GeometryReader { geo in
            let width = geo.size.width
            let x = { (v: Double) -> CGFloat in width * CGFloat(scale.normalized(v)) }
            let labels = Self.spread(x(a ?? 0), x(b ?? 0), gap: Self.labelGap, width: width)

            ZStack(alignment: .topLeading) {
                LinearGradient(stops: stride(from: 0.0, through: 1.0, by: 0.1).map {
                    .init(color: scale.ramp.color(at: $0).color, location: $0)
                }, startPoint: .leading, endPoint: .trailing)
                    .frame(width: width, height: Self.rampHeight)
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
                    .position(x: width / 2, y: Self.lineY)

                ForEach(Self.ticks, id: \.self) { t in
                    Text(t == Self.ticks.last ? "\(Int(t))+" : "\(Int(t))")
                        .font(Theme.Typeface.metric(10, weight: .medium))
                        .foregroundStyle(Theme.inkTertiary)
                        .fixedSize()
                        .position(x: min(max(x(t), 10), width - 12), y: Self.tickY)
                }

                if let world {
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 3, height: 18)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .position(x: x(world), y: Self.lineY)
                    Text(verbatim: "\(tr("country.world")) \(Fmt.number(world, digits: 1))")
                        .font(Theme.Typeface.metric(10.5, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize()
                        .position(x: min(max(x(world), 64), width - 64), y: Self.worldY)
                }
                if let b {
                    marker(tint: CompareSeries.tintB).position(x: x(b), y: Self.lineY)
                    value(b, flag: comparison.b.flag).position(x: labels.1, y: Self.valueY)
                }
                if let a {
                    marker(tint: CompareSeries.tintA).position(x: x(a), y: Self.lineY)
                    value(a, flag: comparison.a.flag).position(x: labels.0, y: Self.valueY)
                }
            }
        }
        .frame(height: 84)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(a: a, b: b, world: world))
    }

    /// Moves two label centres apart until they are at least `gap` apart, keeping both inside the line.
    private static func spread(_ a: CGFloat, _ b: CGFloat, gap: CGFloat, width: CGFloat) -> (CGFloat, CGFloat) {
        let low = min(a, b), high = max(a, b)
        let push = max(0, gap - (high - low)) / 2
        let edge = gap / 2
        let shiftRight = max(0, edge - (low - push))
        let shiftLeft = max(0, (high + push + shiftRight) - (width - edge))
        let newLow = low - push + shiftRight - shiftLeft
        let newHigh = high + push + shiftRight - shiftLeft
        return a <= b ? (newLow, newHigh) : (newHigh, newLow)
    }

    private func value(_ v: Double, flag: String) -> some View {
        HStack(spacing: 4) {
            FlagBadge(flag: flag, size: 16)
            Text(Fmt.number(v, digits: 1))
                .font(Theme.Typeface.metric(12, weight: .bold))
                .foregroundStyle(Theme.ink)
        }
        .fixedSize()
    }

    private func marker(tint: Color) -> some View {
        Circle()
            .fill(tint)
            .overlay(Circle().strokeBorder(Color.white, lineWidth: 2.5))
            .frame(width: Self.markerSize, height: Self.markerSize)
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
    }

    private func accessibilityText(a: Double?, b: Double?, world: Double?) -> String {
        [
            a.map { "\(comparison.a.localizedName) \(Fmt.number($0, digits: 1))" },
            b.map { "\(comparison.b.localizedName) \(Fmt.number($0, digits: 1))" },
            world.map { "\(tr("country.world")) \(Fmt.number($0, digits: 1))" },
        ].compactMap { $0 }.joined(separator: ", ")
    }
}
