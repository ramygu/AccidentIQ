import SwiftUI
import Charts

// MARK: - Overview
//
// The four headline figures and their history in one glass lens. The figures are flat tiles,
// like the ranking's top three; the selected tile's year-by-year series is charted beneath
// them, so the screen needs no separate trend card or mode picker.

/// One year's value of a headline figure.
struct InsightPoint: Identifiable, Equatable {
    let year: Int
    let value: Double
    var id: Int { year }
}

/// A headline figure of the US data, with its yearly series and its colour on the chart.
enum InsightMetric: String, CaseIterable, Identifiable {
    case crashes, injured, fatal, severeShare

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .crashes: "insights.totalCollisions"
        case .injured: "insights.totalCasualties"
        case .fatal: "insights.fatalTotal"
        case .severeShare: "insights.ksiShare"
        }
    }

    var icon: String {
        switch self {
        case .crashes: "car.2.fill"
        case .injured: "person.2.fill"
        case .fatal: "exclamationmark.triangle.fill"
        case .severeShare: "waveform.path.ecg"
        }
    }

    var color: Color {
        switch self {
        case .crashes: Theme.cyan
        case .injured: Theme.violet
        case .fatal: Theme.red
        case .severeShare: Theme.amber
        }
    }

    var isShare: Bool { self == .severeShare }

    func format(_ value: Double) -> String {
        isShare ? Fmt.percent(value, digits: 1) : Fmt.compact(value)
    }

    func axisLabel(_ value: Double) -> String {
        isShare ? Fmt.percent(value, digits: 0) : Fmt.compact(value)
    }

    /// Year-by-year values in year order. Years without data are skipped.
    func points(in stats: CrashStats) -> [InsightPoint] {
        stats.sortedYears.compactMap { year in
            let key = String(year)
            if self == .crashes {
                return stats.crashesByYear[key].map { InsightPoint(year: year, value: Double($0)) }
            }
            guard let row = stats.yearly[key], row.count == 4 else { return nil }
            let injured = Double(row[0] + row[1] + row[2])
            switch self {
            case .injured:
                return InsightPoint(year: year, value: injured)
            case .fatal:
                return InsightPoint(year: year, value: Double(row[0]))
            case .severeShare:
                return injured > 0 ? InsightPoint(year: year, value: Double(row[0] + row[1]) / injured) : nil
            case .crashes:
                return nil
            }
        }
    }

    /// The tile's figure: the total over all years, or the overall share.
    func headline(_ stats: CrashStats) -> String {
        switch self {
        case .crashes: Fmt.compact(Double(stats.totalCrashes))
        case .injured: Fmt.compact(Double(stats.injuredPersons))
        case .fatal: Fmt.compact(Double(stats.fatalPersons))
        case .severeShare:
            Fmt.percent(Double(stats.fatalPersons + stats.seriousPersons) / Double(max(stats.injuredPersons, 1)), digits: 1)
        }
    }

    /// The line under the figure that puts it in proportion.
    func detail(_ stats: CrashStats) -> String {
        switch self {
        case .crashes:
            let perYear = Double(stats.totalCrashes) / Double(max(stats.sortedYears.count, 1))
            return String(format: tr("insights.kpi.perYear"), Fmt.compact(perYear))
        case .injured:
            let perCrash = Double(stats.injuredPersons) / Double(max(stats.totalCrashes, 1))
            return String(format: tr("insights.kpi.perCrash"), Fmt.number(perCrash, digits: 2))
        case .fatal:
            let share = Double(stats.fatalPersons) / Double(max(stats.injuredPersons, 1))
            return String(format: tr("insights.kpi.ofInjured"), Fmt.percent(share, digits: 2))
        case .severeShare:
            return tr("insights.ksiSub")
        }
    }
}

/// The headline tiles over the selected figure's chart, in one hero lens.
struct InsightsOverview: View {
    let stats: CrashStats
    @Binding var selection: InsightMetric

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassCard(padding: 20, radius: Theme.Radius.hero, variant: .regular) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 8) {
                    ForEach(InsightMetric.allCases) { metric in
                        InsightMetricTile(
                            metric: metric,
                            value: metric.headline(stats),
                            detail: metric.detail(stats),
                            selected: selection == metric
                        ) {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { selection = metric }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                InsightTrendChart(metric: selection, points: selection.points(in: stats))
                    .padding(.horizontal, 4)
            }
        }
    }
}

// MARK: - Tile

/// A headline figure as a flat tile. Its icon sits large and faint in the corner, like the
/// rank numerals of the ranking's top three; the dot is the colour of its line on the chart.
private struct InsightMetricTile: View {
    let metric: InsightMetric
    let value: String
    let detail: String
    let selected: Bool
    let onSelect: () -> Void

    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let radius: CGFloat = Theme.Radius.inner + 2

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let ink: Color = selected ? .black : Theme.ink
        let secondaryInk: Color = selected ? Color.black.opacity(0.62) : Theme.inkSecondary
        let tertiaryInk: Color = selected ? Color.black.opacity(0.5) : Theme.inkTertiary

        Button(action: onSelect) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: metric.icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(selected ? Color.black.opacity(0.08) : Color.white.opacity(0.08))
                    .padding(.top, 12)
                    .padding(.trailing, 12)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(metric.color)
                            .frame(width: 7, height: 7)
                            .padding(.top, 4)
                        Text(tr(metric.titleKey))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.trailing, 48)

                    Spacer(minLength: 12)

                    Text(value)
                        .font(Theme.Typeface.metric(28, weight: .bold))
                        .latinTracking(-0.6)
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(detail)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(tertiaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, 2)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(minHeight: 118)
            .frame(maxHeight: .infinity)
            .background {
                if selected {
                    shape.fill(Color.white.opacity(0.95))
                        .shadow(color: .black.opacity(0.30), radius: 8, y: 3)
                } else {
                    shape.fill(Color.white.opacity(hover ? 0.10 : 0.055))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(SidebarTabButtonStyle())
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hover = hovering }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr(metric.titleKey))
        .accessibilityValue("\(value), \(detail)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Chart

/// The selected figure by year: latest, peak and change on top, then the area chart.
private struct InsightTrendChart: View {
    let metric: InsightMetric
    let points: [InsightPoint]

    var body: some View {
        let first = points.first
        let last = points.last
        let peak = points.max(by: { $0.value < $1.value })
        let change: Double? = {
            guard let from = first?.value, let to = last?.value, from > 0 else { return nil }
            return (to - from) / from
        }()
        let color = metric.color

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 26) {
                if let last {
                    InlineStat(title: String(last.year), value: metric.format(last.value))
                }
                if let peak {
                    InlineStat(title: tr("insights.peak") + " · " + String(peak.year),
                               value: metric.format(peak.value), dot: color)
                }
                if let change, let first, let last {
                    InlineStat(title: ltrIsolated("\(first.year)–\(last.year)"),
                               value: (change >= 0 ? "+" : "") + Fmt.percent(change, digits: 0),
                               dot: change <= 0 ? Theme.green : Theme.red)
                }
                Spacer(minLength: 0)
            }
            .contentTransition(.numericText())

            Chart {
                ForEach(points) { point in
                    AreaMark(x: .value("Year", point.year), y: .value("Value", point.value))
                        .foregroundStyle(
                            LinearGradient(colors: [color.opacity(0.36), color.opacity(0.1), .clear],
                                           startPoint: .top, endPoint: .bottom)
                        )
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Year", point.year), y: .value("Value", point.value))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
                if let peak {
                    PointMark(x: .value("Year", peak.year), y: .value("Value", peak.value))
                        .symbolSize(190)
                        .foregroundStyle(color.opacity(0.28))
                    PointMark(x: .value("Year", peak.year), y: .value("Value", peak.value))
                        .symbolSize(70)
                        .foregroundStyle(color)
                }
                if let last {
                    PointMark(x: .value("Year", last.year), y: .value("Value", last.value))
                        .symbolSize(80)
                        .foregroundStyle(.white)
                }
            }
            .chartXScale(domain: (first?.year ?? 2019)...(last?.year ?? 2024), range: .plotDimension(padding: 22))
            .chartXAxis {
                AxisMarks(preset: .aligned, values: points.map(\.year)) { value in
                    // A handful of year labels always fits; keep Charts from dropping the last one.
                    AxisValueLabel(collisionResolution: .disabled) {
                        if let year = value.as(Int.self) {
                            Text(String(year)).font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(metric.axisLabel(number)).font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(height: 200)
            .environment(\.layoutDirection, .leftToRight)
        }
    }
}
