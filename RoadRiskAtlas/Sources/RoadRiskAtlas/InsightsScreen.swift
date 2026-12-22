import SwiftUI
import Charts

struct InsightsScreen: View {
    @EnvironmentObject var app: AppState
    @State private var selectedDim: String = "road_user"
    @State private var dimMetric: String = "ksi" // "ksi", "fatal", "volume"
    @State private var metric: InsightMetric = .fatal
    @State private var heatmapMode: String = "ksi" // "volume", "ksi"

    var body: some View {
        ZStack {
            ScreenBackground()
            if let stats = app.crashStats {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                        header(stats: stats)
                        InsightsOverview(stats: stats, selection: $metric)
                        dimensionCard(stats: stats)
                        heatmapCard(stats: stats)
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 38)
                    .padding(.bottom, 34)
                }
                .scrollIndicators(.never)
            } else {
                ProgressView().controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Header

    func header(stats: CrashStats) -> some View {
        ScreenHeader(title: tr("insights.title")) {
            HStack(spacing: 8) {
                PredictPill(text: stats.span, icon: "calendar")
                Text(tr("insights.source"))
                    .font(Theme.Typeface.body)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
        } trailing: {
            PredictPill(text: String(format: tr("insights.sample"), Fmt.compact(Double(stats.samplePersons))),
                        icon: "person.3.fill")
        }
    }

    // MARK: - Severity by Factor Card

    func dimensionCard(stats: CrashStats) -> some View {
        struct Row: Identifiable {
            let code: String
            let label: String
            let fatal: Int
            let serious: Int
            let minor: Int
            let uninjured: Int
            var total: Int { fatal + serious + minor + uninjured }
            var ksiRate: Double { total > 0 ? Double(fatal + serious) / Double(total) : 0 }
            var fatalRate: Double { total > 0 ? Double(fatal) / Double(total) : 0 }
            var id: String { code }
        }
        let raw = stats.dims[selectedDim] ?? [:]
        let rows: [Row] = raw.compactMap { k, v in
            guard v.count == 4, k != "unknown" else { return nil }
            return Row(code: k, label: FeatureLabels.statLabel(selectedDim, code: k),
                       fatal: v[0], serious: v[1], minor: v[2], uninjured: v[3])
        }.sorted { a, b in
            if let ra = FeatureLabels.ordinalRank(selectedDim, code: a.code),
               let rb = FeatureLabels.ordinalRank(selectedDim, code: b.code) {
                return ra < rb
            }
            switch dimMetric {
            case "fatal": return a.fatalRate > b.fatalRate
            case "volume": return a.total > b.total
            default: return a.ksiRate > b.ksiRate
            }
        }
        let maxVal = rows.map { r -> Double in
            switch dimMetric {
            case "fatal": return r.fatalRate
            case "volume": return Double(r.total)
            default: return r.ksiRate
            }
        }.max() ?? 1

        let barColor: Color = dimMetric == "fatal" ? Theme.red : (dimMetric == "volume" ? Theme.cyan : Theme.amber)
        return GlassSection(title: tr("insights.byFactor"), subtitle: ltrIsolated(stats.span)) {
            // Both controls sit on the canvas beside the title, never as glass on the lens.
            HStack(spacing: 10) {
                FactorMenu(selection: $selectedDim)
                LiquidGlassSegmentedPicker(
                    selection: $dimMetric,
                    options: [
                        .init(value: "ksi", title: tr("insights.metric.ksi")),
                        .init(value: "fatal", title: tr("insights.metric.fatal")),
                        .init(value: "volume", title: tr("insights.metric.volume"))
                    ]
                )
                .frame(width: 360)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                let isOrdinal = FeatureLabels.ordinalRank(selectedDim, code: rows.first?.code ?? "") != nil
                let points: [FactorPoint] = rows.map { r in
                    let val: Double = dimMetric == "fatal" ? r.fatalRate : (dimMetric == "volume" ? Double(r.total) : r.ksiRate)
                    return FactorPoint(
                        code: r.code,
                        label: r.label,
                        detail: "\(Fmt.compact(Double(r.total))) \(tr("insights.people"))",
                        value: val,
                        valueText: dimMetric == "volume" ? Fmt.compact(val) : Fmt.percent(val, digits: dimMetric == "fatal" ? 2 : 1)
                    )
                }
                // Ordered factors (hour, speed, weekday, age) read as a column chart in their
                // natural order; the others as a ranked two-column list. Neither scrolls.
                if isOrdinal {
                    FactorColumnChart(points: points, color: barColor, isPercent: dimMetric != "volume")
                        .frame(height: 220)
                } else {
                    FactorGrid(points: points, maxValue: maxVal, color: barColor)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Day × Hour Risk Matrix Card

    func heatmapCard(stats: CrashStats) -> some View {
        let matrix = stats.heatmap
        var maxCell: Double = 1e-9
        var minCell: Double = .greatestFiniteMagnitude
        for d in 0..<min(7, matrix.count) {
            for h in 0..<min(24, matrix[d].count) {
                let c = matrix[d][h]
                let tot = Double(c.reduce(0, +))
                let v = heatmapMode == "volume" ? tot : (tot > 0 ? Double(c[0] + c[1]) / tot : 0)
                if v > maxCell { maxCell = v }
                if v > 0 && v < minCell { minCell = v }
            }
        }
        if minCell == .greatestFiniteMagnitude { minCell = 0 }

        let peakText = heatmapMode == "volume" ? Fmt.compact(maxCell) : Fmt.percent(maxCell, digits: 1)
        let lowText = heatmapMode == "volume" ? Fmt.compact(minCell) : Fmt.percent(minCell, digits: 1)

        return GlassSection(title: tr("insights.heatmapTitle"), subtitle: ltrIsolated(stats.span)) {
            LiquidGlassSegmentedPicker(
                selection: $heatmapMode,
                options: [
                    .init(value: "ksi", title: tr("insights.metric.ksi")),
                    .init(value: "volume", title: tr("insights.metric.volume"))
                ]
            )
            .frame(width: 210)
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 4.5) {
                    ForEach(0..<min(7, matrix.count), id: \.self) { d in
                        let isWeekend = (d == 0 || d == 6)
                        HStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(isWeekend ? Theme.amber : Color.white.opacity(0.28))
                                    .frame(width: 4.5, height: 4.5)
                                Text(FeatureLabels.option("day_of_week", code: String(d + 1)))
                                    .font(.system(size: 11, weight: isWeekend ? .semibold : .medium))
                                    .foregroundStyle(isWeekend ? .white : .white.opacity(0.82))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(width: 78, alignment: .leading)

                            Canvas { ctx, size in
                                let gap: CGFloat = 3.2
                                let cellW = max(1, (size.width - gap * 23) / 24)
                                let row = matrix[d]
                                for h in 0..<min(24, row.count) {
                                    let c = row[h]
                                    let tot = Double(c.reduce(0, +))
                                    let v = heatmapMode == "volume" ? tot : (tot > 0 ? Double(c[0] + c[1]) / tot : 0)
                                    let norm = min(1, max(0, heatmapMode == "volume" ? v / maxCell : (v - minCell) / max(1e-4, maxCell - minCell)))
                                    let color = ColorRamp.danger.color(at: norm).color
                                    let rect = CGRect(x: CGFloat(h) * (cellW + gap), y: 0, width: cellW, height: size.height)
                                    let path = Path(roundedRect: rect, cornerRadius: 4.5)
                                    ctx.fill(
                                        path,
                                        with: .color(color.opacity(0.24 + 0.76 * norm))
                                    )
                                    ctx.stroke(
                                        path,
                                        with: .color(Color.white.opacity(0.08 + 0.22 * norm)),
                                        lineWidth: 0.65
                                    )
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 28)
                        }
                    }

                    HStack(spacing: 6) {
                        Spacer().frame(width: 78)
                        GeometryReader { geometry in
                            let cellWidth = max(0, (geometry.size.width - 23 * 3.2) / 24)
                            ForEach([0, 4, 8, 12, 16, 20, 23], id: \.self) { h in
                                Text(String(format: "%02d", h))
                                    .font(.system(size: 10, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.textSecondary)
                                    .position(x: CGFloat(h) * (cellWidth + 3.2) + cellWidth / 2, y: 7)
                            }
                        }
                        .frame(height: 14)
                    }
                    .padding(.top, 3)
                }
                .environment(\.layoutDirection, .leftToRight)

                // Scale and the one-line reading of the matrix.
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(lowText)
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.green)
                        LinearGradient(
                            stops: stride(from: 0.0, through: 1.0, by: 0.2).map {
                                .init(color: ColorRamp.danger.color(at: $0).color, location: $0)
                            },
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 110, height: 6)
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
                        Text(peakText)
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.pink)
                        Spacer()
                    }
                    .environment(\.layoutDirection, .leftToRight)

                    Text(tr("insights.heatmapHint"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Factor breakdown

/// One value of a factor, resolved for display.
private struct FactorPoint: Identifiable {
    let code: String
    let label: String
    let detail: String
    let value: Double
    let valueText: String
    var id: String { code }
}

/// Ranked values in two columns (1–5 on the first, 6–10 on the second) in one flat inset
/// tray, like the globe's ranking. The leader's bar is in full colour.
private struct FactorGrid: View {
    let points: [FactorPoint]
    let maxValue: Double
    let color: Color

    static let trayRadius: CGFloat = 18
    static let trayInset: CGFloat = 4

    var body: some View {
        let half = (points.count + 1) / 2
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
            ForEach(0..<half, id: \.self) { row in
                if row > 0 {
                    GridRow {
                        divider
                        divider.opacity(points.indices.contains(row + half) ? 1 : 0)
                    }
                }
                GridRow {
                    ForEach([row, row + half], id: \.self) { index in
                        if points.indices.contains(index) {
                            let p = points[index]
                            FactorRow(rank: index + 1, label: p.label, detail: p.detail, valueText: p.valueText,
                                      fraction: max(0.03, min(1, p.value / max(maxValue, 1e-9))),
                                      color: index == 0 ? color : color.opacity(0.5))
                        } else {
                            Color.clear.frame(height: 1)
                        }
                    }
                }
            }
        }
        .padding(Self.trayInset)
        .background(
            RoundedRectangle(cornerRadius: Self.trayRadius, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
    }

    private var divider: some View {
        ListDivider(inset: FactorRow.textInset)
            .padding(.trailing, 10)
    }
}

/// Ordered values as columns, the highest in full colour with its value on top.
private struct FactorColumnChart: View {
    let points: [FactorPoint]
    let color: Color
    let isPercent: Bool

    /// At most about a dozen axis labels, so 24 hours never collide.
    private var axisLabels: [String] {
        let step = max(1, Int((Double(points.count) / 12).rounded(.up)))
        return points.enumerated().filter { $0.offset % step == 0 }.map(\.element.label)
    }

    var body: some View {
        let peak = points.max(by: { $0.value < $1.value })
        Chart(points) { p in
            BarMark(x: .value("Value", p.label), y: .value("Share", p.value))
                .foregroundStyle(p.id == peak?.id ? color : color.opacity(0.42))
                .cornerRadius(4)
                .annotation(position: .top, spacing: 3) {
                    if p.id == peak?.id {
                        Text(p.valueText)
                            .font(.system(size: 10.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.ink)
                    }
                }
        }
        .chartXAxis {
            AxisMarks(values: axisLabels) { _ in
                AxisValueLabel()
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                AxisValueLabel {
                    if let d = v.as(Double.self) {
                        Text(isPercent ? Fmt.percent(d, digits: 0) : Fmt.compact(d))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                }
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - Factor picker

/// The factor to break severity down by, as a glass capsule menu beside the section title.
private struct FactorMenu: View {
    @Binding var selection: String
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Menu {
            Picker(tr("insights.byFactor"), selection: $selection) {
                ForEach(FeatureLabels.statsKeys, id: \.self) { k in
                    Label(FeatureLabels.title(k), systemImage: FeatureLabels.icon(k)).tag(k)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: FeatureLabels.icon(selection))
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(hovering ? Theme.ink : Theme.inkSecondary)
                Text(FeatureLabels.title(selection))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(hovering ? Theme.inkSecondary : Theme.inkTertiary)
                    .padding(.leading, 2)
            }
            .padding(.leading, 13)
            .padding(.trailing, 11)
            .padding(.vertical, 7)
            .frame(minHeight: 34)
            .nativeLiquidGlass(variant: .clear, interactive: true, in: Capsule())
            .overlay {
                Capsule()
                    .fill(Color.white.opacity(hovering ? 0.06 : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .animation(reduceMotion ? nil : Theme.quickSpring, value: hovering)
        .onHover { hovering = $0 }
        .accessibilityLabel(tr("insights.byFactor"))
        .accessibilityValue(FeatureLabels.title(selection))
    }
}

// MARK: - Factor row

/// One factor value in the tray: rounded rank numeral, label with its count, a compact bar on
/// a shared scale and the value. Same rhythm as the globe's ranking rows; hue only on the bar.
private struct FactorRow: View {
    let rank: Int?
    let label: String
    let detail: String
    let valueText: String
    let fraction: Double
    let color: Color

    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barWidth: CGFloat = 92
    private static let padding: CGFloat = 8
    private static let rankWidth: CGFloat = 26
    /// Hairlines start at the label (padding + rank + spacing).
    static let textInset: CGFloat = padding + rankWidth + 10

    var body: some View {
        // Concentric with the tray: its radius minus the inset.
        let shape = RoundedRectangle(cornerRadius: FactorGrid.trayRadius - FactorGrid.trayInset, style: .continuous)

        HStack(alignment: .center, spacing: 10) {
            if let rank {
                Text("\(rank)")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.3))
                    .frame(width: Self.rankWidth)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(Theme.Typeface.metric(10.5, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
            }
            Spacer(minLength: 8)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(color)
                    .frame(width: max(5, Self.barWidth * fraction))
            }
            .frame(width: Self.barWidth, height: 5)
            .environment(\.layoutDirection, .leftToRight)
            Text(valueText)
                .font(Theme.Typeface.metric(14, weight: .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 50, alignment: .trailing)
        }
        .padding(.horizontal, Self.padding)
        .padding(.vertical, 10)
        .background(shape.fill(Color.white.opacity(hover ? 0.07 : 0)))
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hover = hovering }
        }
        .accessibilityElement(children: .combine)
    }
}
