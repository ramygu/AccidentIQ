import SwiftUI
import Charts

// MARK: - Shared chart pieces

/// Series keys and colours used across the comparison charts. The pair is the app's own
/// comparison pair (cyan and violet, as in the model benchmark on the Model screen). It stays
/// distinct under colour blindness, and every legend names the countries as well.
enum CompareSeries {
    static let tintA = Theme.cyan
    static let tintB = Theme.violet

    static let a = "a"
    static let b = "b"
    static let world = "world"

    static func tint(_ key: String) -> Color {
        switch key {
        case a: return tintA
        case b: return tintB
        default: return Color.white.opacity(0.55)
        }
    }
}

struct ComparePoint: Identifiable {
    let series: String
    let year: Int
    let value: Double
    var id: String { "\(series)-\(year)" }

    static func points(_ key: String, _ values: [Double?], years: [Int]) -> [ComparePoint] {
        years.enumerated().compactMap { i, year in
            CountryComparison.value(values, at: i).map { ComparePoint(series: key, year: year, value: $0) }
        }
    }
}

/// Axis label in the style of the app's other charts.
struct CompareAxisLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium))
    }
}

// MARK: - Trend

/// Both countries' rates over the whole WHO series with the world average, drawn like the
/// app's other trend charts: a soft gradient under each line, rounded curves, a dashed world
/// line. Hovering a year moves the readout in the legend; clicking makes it the comparison year.
struct CompareTrendCard: View {
    let comparison: CountryComparison
    let onSelectYear: (Int) -> Void

    @State private var hoverYear: Int?

    private var points: [ComparePoint] {
        let cmp = comparison
        let keyed: [(String, [Double?])] = [
            (CompareSeries.world, cmp.world.aggregates["GLOBAL"] ?? []),
            (CompareSeries.a, cmp.a.rate),
            (CompareSeries.b, cmp.b.rate),
        ]
        return keyed.flatMap { key, values in ComparePoint.points(key, values, years: cmp.years) }
    }

    var body: some View {
        let cmp = comparison
        let pts = points

        GlassSection(title: tr("compare.trend.title"), subtitle: tr("compare.trend.subtitle")) {
            VStack(alignment: .leading, spacing: 16) {
                legend(pts, year: hoverYear ?? cmp.year)
                chart(pts, cmp: cmp)
                    .frame(height: 250)
            }
        }
    }

    private func legend(_ pts: [ComparePoint], year: Int) -> some View {
        let value = { (key: String) in pts.first { $0.series == key && $0.year == year }?.value }
        let entries: [(String, String)] = [
            (CompareSeries.a, comparison.a.localizedName),
            (CompareSeries.b, comparison.b.localizedName),
            (CompareSeries.world, tr("country.world")),
        ]

        return HStack(spacing: 18) {
            ForEach(entries, id: \.0) { key, name in
                HStack(spacing: 6) {
                    Capsule()
                        .fill(CompareSeries.tint(key))
                        .frame(width: 12, height: key == CompareSeries.world ? 2 : 3)
                    Text(name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                    Text(value(key).map { Fmt.number($0, digits: 1) } ?? "—")
                        .font(Theme.Typeface.metric(13, weight: .bold))
                        .foregroundStyle(Theme.ink)
                }
            }
            Spacer(minLength: 8)
            PredictPill(text: String(year), icon: "calendar")
        }
    }

    private func chart(_ pts: [ComparePoint], cmp: CountryComparison) -> some View {
        let markerYear = hoverYear ?? cmp.year
        let markers = pts.filter { $0.year == markerYear && $0.series != CompareSeries.world }

        return Chart {
            ForEach(pts) { p in
                if p.series != CompareSeries.world {
                    AreaMark(
                        x: .value("Year", p.year),
                        y: .value("Value", p.value),
                        series: .value("Series", p.series),
                        stacking: .unstacked
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [CompareSeries.tint(p.series).opacity(0.28), CompareSeries.tint(p.series).opacity(0.04), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)
                }
                LineMark(x: .value("Year", p.year), y: .value("Value", p.value), series: .value("Series", p.series))
                    .foregroundStyle(CompareSeries.tint(p.series))
                    .lineStyle(
                        p.series == CompareSeries.world
                            ? StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                            : StrokeStyle(lineWidth: 2.8, lineCap: .round)
                    )
                    .interpolationMethod(.catmullRom)
            }
            RuleMark(x: .value("Year", markerYear))
                .foregroundStyle(Color.white.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ForEach(markers) { p in
                PointMark(x: .value("Year", p.year), y: .value("Value", p.value))
                    .symbolSize(170)
                    .foregroundStyle(CompareSeries.tint(p.series).opacity(0.28))
                PointMark(x: .value("Year", p.year), y: .value("Value", p.value))
                    .symbolSize(60)
                    .foregroundStyle(Color.white)
            }
        }
        .chartXSelection(value: $hoverYear)
        .chartXScale(domain: (cmp.years.first ?? 2000)...(cmp.years.last ?? 2023))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 8)) { v in
                AxisValueLabel {
                    if let y = v.as(Int.self) { CompareAxisLabel(text: String(y)) }
                }
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { v in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                AxisValueLabel {
                    if let d = v.as(Double.self) {
                        CompareAxisLabel(text: Fmt.number(d, digits: 0))
                    }
                }
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .onTapGesture {
            if let hoverYear { onSelectYear(hoverYear) }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel(tr("compare.trend.title"))
    }
}
