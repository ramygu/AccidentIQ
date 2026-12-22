import SwiftUI
import Charts

// MARK: - Country detail
//
// Content of the globe inspector: flat sections divided by hairlines, scrolling under a fixed header.
// Hue only marks data: the country's map color, the trend line, the sex comparison.

struct CountryCard: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        if let c = app.selectedCountry, let world = app.world {
            let accent = app.color(for: c)

            VStack(alignment: .leading, spacing: 14) {
                header(c)
                Hairline()
                // The inspector hugs the details when they fit, and scrolls them when they don't.
                ViewThatFits(in: .vertical) {
                    details(c, world: world, accent: accent)
                    ScrollView {
                        details(c, world: world, accent: accent)
                            .padding(.bottom, 8)
                    }
                    .scrollIndicators(.never)
                    .scrollEdgeFade(top: 4, bottom: 14)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: Sections

    private func details(_ c: Country, world: WorldStats, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                hero(c, accent: accent)
                if let low = c.low, let high = c.high {
                    UncertaintyRange(
                        low: low,
                        high: high,
                        estimate: c.rate.last ?? nil,
                        year: world.latestYear,
                        tint: accent,
                        // The interval is always a rate; name the unit when the hero shows another metric.
                        unit: app.metric == .rate ? nil : tr("metric.rate.unit")
                    )
                }
            }

            Hairline()

            stats(c)

            Hairline()

            CountryTrendChart(country: c, world: world, year: app.year)

            if let male = c.male, let female = c.female {
                Hairline()
                SexComparison(male: male, female: female)
            }
        }
        .padding(.vertical, 2)
    }

    /// Back to the ranking on the leading side, then the country, then "compare with".
    private func header(_ c: Country) -> some View {
        HStack(alignment: .center, spacing: 10) {
            GlassIconButton(icon: "chevron.backward", help: tr("country.back"), size: 28) {
                app.select(nil)
            }

            FlagBadge(flag: c.flag, size: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(c.localizedName)
                    .font(.system(size: 17.5, weight: .bold))
                    .latinTracking(-0.2)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                Text(c.region.isEmpty ? c.iso : "\(app.regionName(c.region)) · \(c.iso)")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            GlassIconButton(icon: "square.split.2x1", help: tr("compare.withThis"), size: 28) {
                app.compare(with: c.iso)
            }
        }
    }

    private func hero(_ c: Country, accent: Color) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(app.valueText(c))
                    .font(Theme.Typeface.metric(52, weight: .bold))
                    .latinTracking(-1.4)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                HStack(spacing: 6) {
                    Circle()
                        .fill(accent)
                        .frame(width: 7, height: 7)
                        .shadow(color: accent.opacity(0.6), radius: 3)
                    Text("\(tr(app.metric.unitKey)) · \(String(app.year))")
                        .font(Theme.Typeface.callout)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let rank = app.rank(of: c.iso) {
                RankRing(rank: rank, total: app.ranked.count, tint: accent)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: app.valueText(c))
    }

    private func stats(_ c: Country) -> some View {
        let change = app.value(c, metric: .change)
        return HStack(alignment: .top, spacing: 12) {
            StatCell(title: tr("country.deaths"), value: app.valueText(c, metric: .deaths))
            VerticalHairline()
                .padding(.vertical, 2)
            StatCell(
                title: tr("country.since2000"),
                value: app.valueText(c, metric: .change),
                trend: change.map { $0 <= 0 ? StatCell.Trend.down : .up }
            )
            if let population = c.population {
                VerticalHairline()
                    .padding(.vertical, 2)
                StatCell(title: tr("country.pop"), value: Fmt.compact(population))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Pieces

private struct StatCell: View {
    enum Trend { case up, down }

    let title: String
    let value: String
    var trend: Trend? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(spacing: 3.5) {
                if let trend {
                    // Fewer deaths than in 2000 is good news; more is bad news.
                    Image(systemName: trend == .down ? "arrow.down.right" : "arrow.up.right")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(trend == .down ? Theme.green : Theme.red)
                }
                Text(value)
                    .font(Theme.Typeface.metric(16.5, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// Where the country sits in the ranking: a full ring is first place.
private struct RankRing: View {
    let rank: Int
    let total: Int
    let tint: Color

    private var progress: Double {
        total > 1 ? 1 - Double(rank - 1) / Double(total - 1) : 1
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.10), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(0.45), radius: 4)
                Text("\(rank)")
                    .font(Theme.Typeface.metric(rank < 100 ? 17 : 14, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
            }
            .frame(width: 52, height: 52)
            .environment(\.layoutDirection, .leftToRight)

            Text(String(format: tr("country.rankOf"), total))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: rank)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: tr("country.rankA11y"), rank, total))
    }
}

/// The WHO 95% uncertainty interval drawn as a range on a 0-based track,
/// with the point estimate it belongs to.
private struct UncertaintyRange: View {
    let low: Double
    let high: Double
    let estimate: Double?
    let year: Int
    /// The country's map colour.
    var tint: Color = .white
    var unit: String? = nil

    private static let trackHeadroom = 1.12

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("\(tr("country.ci").trimmingCharacters(in: .whitespaces)) · \(String(year))")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 6)
                Text("\(Fmt.number(low, digits: 1)) – \(Fmt.number(high, digits: 1))")
                    .font(Theme.Typeface.metric(11, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .environment(\.layoutDirection, .leftToRight)
                if let unit {
                    Text(unit)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }

            GeometryReader { geo in
                let upper = max(high, estimate ?? 0, 0.1) * Self.trackHeadroom
                let x = { (v: Double) -> CGFloat in geo.size.width * CGFloat(min(max(v / upper, 0), 1)) }
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 3)
                    Capsule()
                        .fill(tint.opacity(0.5))
                        .frame(width: max(6, x(high) - x(low)), height: 6)
                        .offset(x: x(low))
                    if let estimate {
                        Capsule()
                            .fill(tint)
                            .overlay(Capsule().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.75))
                            .frame(width: 3, height: 14)
                            .offset(x: x(estimate) - 1.5)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            .environment(\.layoutDirection, .leftToRight)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rate history of the country against the world average, with the timeline year marked.
private struct CountryTrendChart: View {
    let country: Country
    let world: WorldStats
    let year: Int

    var body: some View {
        let years = world.years
        let global = world.aggregates["GLOBAL"] ?? []
        let yearIndex = years.firstIndex(of: year)
        let current: Double? = yearIndex.flatMap { country.rate.indices.contains($0) ? country.rate[$0] : nil }

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                legend(Theme.cyan, country.localizedName, dashed: false)
                legend(.white.opacity(0.75), tr("country.world"), dashed: true)
                Spacer(minLength: 4)
                Text(tr("metric.rate.unit"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1)
            }

            Chart {
                ForEach(Array(years.enumerated()), id: \.offset) { i, y in
                    if global.indices.contains(i), let g = global[i] {
                        LineMark(x: .value("y", y), y: .value("v", g), series: .value("s", "global"))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            .interpolationMethod(.catmullRom)
                    }
                    if country.rate.indices.contains(i), let r = country.rate[i] {
                        AreaMark(x: .value("y", y), y: .value("v", r), series: .value("s", "country"))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Theme.cyan.opacity(0.34), Theme.cyan.opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.catmullRom)
                        LineMark(x: .value("y", y), y: .value("v", r), series: .value("s", "country"))
                            .foregroundStyle(Theme.cyan)
                            .lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .interpolationMethod(.catmullRom)
                    }
                }
                RuleMark(x: .value("year", year))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if let current {
                    PointMark(x: .value("year", year), y: .value("v", current))
                        .symbolSize(70)
                        .foregroundStyle(.white)
                    PointMark(x: .value("year", year), y: .value("v", current))
                        .symbolSize(26)
                        .foregroundStyle(Theme.cyan)
                }
            }
            .chartXScale(domain: (years.first ?? 2000)...(years.last ?? 2023))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let v = value.as(Int.self) {
                            Text(String(v)).font(.system(size: 10, weight: .medium))
                        }
                    }
                    .foregroundStyle(Theme.inkTertiary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel().foregroundStyle(Theme.inkTertiary)
                }
            }
            .frame(height: 112)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func legend(_ color: Color, _ text: String, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 12, height: dashed ? 2 : 3)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
    }
}

/// Male and female rates as two labelled bars on one shared scale, with the ratio beside the title.
private struct SexComparison: View {
    let male: Double
    let female: Double

    private static let minimumRatioBase = 0.05
    private static let labelWidth: CGFloat = 58

    var body: some View {
        let peak = max(male, female, 0.1)

        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                SectionLabel(text: tr("country.sex"))
                Spacer(minLength: 6)
                if female > Self.minimumRatioBase {
                    Text("×\(Fmt.number(male / female, digits: 1))")
                        .font(Theme.Typeface.metric(12.5, weight: .bold))
                        .foregroundStyle(Theme.inkSecondary)
                        .environment(\.layoutDirection, .leftToRight)
                        .help(tr("country.sexRatio"))
                }
            }
            row(label: tr("country.male"), value: male, fraction: male / peak, tint: Theme.blue)
            row(label: tr("country.female"), value: female, fraction: female / peak, tint: Theme.pink)
        }
    }

    private func row(label: String, value: Double, fraction: Double, tint: Color) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 6.5, height: 6.5)
                Text(label)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            .frame(width: Self.labelWidth, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.09))
                    Capsule()
                        .fill(tint)
                        .shadow(color: tint.opacity(0.35), radius: 3)
                        .frame(width: max(6, geo.size.width * CGFloat(min(max(fraction, 0), 1))))
                }
            }
            // Magnitude, not time: the bar grows from its label in either reading direction.
            .frame(height: 6.5)

            Text(Fmt.number(value, digits: 1))
                .font(Theme.Typeface.metric(13.5, weight: .bold))
                .foregroundStyle(Theme.ink)
                .frame(minWidth: 32, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
