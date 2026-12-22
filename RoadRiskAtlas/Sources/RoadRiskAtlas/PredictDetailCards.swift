import SwiftUI
import Charts

struct ProfileCard: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: PredictorModel
    let base: Baselines
    private let series = "severe"

    /// Numeric inputs draw as a line; categorical inputs as bars.
    private static let numeric: Set<String> = ["hour", "speed_limit", "vehicle_age"]
    private var isNumeric: Bool { Self.numeric.contains(model.vary) }

    private func value(_ p: ProfilePoint) -> Double {
        series == "fatal" ? p.prediction.probability("Fatal")
                          : p.prediction.probability("Fatal") + p.prediction.probability("Serious")
    }

    var body: some View {
        let baseline = series == "fatal" ? base.fatal : base.severe
        let seriesColor = series == "fatal" ? Theme.red : Theme.cyan
        let current: String = {
            switch model.vary {
            case "hour": return String(model.hour)
            case "speed_limit": return String(model.speed)
            case "vehicle_age": return String(model.vehicleAge)
            default: return model.values[model.vary] ?? ""
            }
        }()
        GlassSection(title: tr("profile.title")) {
            VStack(alignment: .leading, spacing: 14) {
                LiquidGlassSegmentedPicker(
                    selection: $model.vary,
                    options: [
                        .init(value: "hour", title: tr("feature.hour")),
                        .init(value: "speed_limit", title: tr("feature.speed_limit")),
                        .init(value: "vehicle_age", title: tr("feature.vehicle_age")),
                        .init(value: "age_group", title: tr("feature.age_group"))
                    ]
                )

                Chart {
                    ForEach(model.profile) { pt in
                        if isNumeric {
                            AreaMark(x: .value("x", pt.value.number ?? 0), y: .value("p", value(pt)))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [seriesColor.opacity(0.28), .clear],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .interpolationMethod(.catmullRom)
                            LineMark(x: .value("x", pt.value.number ?? 0), y: .value("p", value(pt)))
                                .foregroundStyle(seriesColor)
                                .lineStyle(StrokeStyle(lineWidth: 2.8, lineCap: .round))
                                .interpolationMethod(.catmullRom)
                        } else {
                            let isCurrent = pt.value.string == current
                            BarMark(x: .value("x", FeatureLabels.option(model.vary, code: pt.value.string)),
                                    y: .value("p", value(pt)))
                                .foregroundStyle(
                                    isCurrent
                                        ? AnyShapeStyle(LinearGradient(colors: [seriesColor, seriesColor.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                                        : AnyShapeStyle(LinearGradient(colors: [Color.white.opacity(0.26), Color.white.opacity(0.10)], startPoint: .top, endPoint: .bottom))
                                )
                                .cornerRadius(5)
                        }
                    }
                    if isNumeric, let cur = model.profile.first(where: { $0.value.string == current }) {
                        RuleMark(x: .value("x", Double(current) ?? 0))
                            .foregroundStyle(Color.white.opacity(0.28))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        PointMark(x: .value("x", Double(current) ?? 0), y: .value("p", value(cur)))
                            .symbolSize(220)
                            .foregroundStyle(seriesColor.opacity(0.3))
                        PointMark(x: .value("x", Double(current) ?? 0), y: .value("p", value(cur)))
                            .symbolSize(60)
                            .foregroundStyle(.white)
                    }
                    RuleMark(y: .value("avg", baseline))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                        .annotation(position: .top, alignment: .leading) {
                            Text(tr("profile.avg"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { v in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                        AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.percent(d, digits: 0)) } }.foregroundStyle(Theme.textSecondary)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: isNumeric ? 8 : 7)) { v in
                        AxisValueLabel {
                            if model.vary == "hour", let d = v.as(Double.self) { Text(String(format: "%02d", Int(d))) }
                            else if isNumeric, let d = v.as(Double.self) { Text(Fmt.number(d)) }
                            else if let s = v.as(String.self) {
                                Text(s).font(.system(size: 10)).lineLimit(3)
                                    .multilineTextAlignment(.center)
                            }
                        }.foregroundStyle(Theme.textSecondary)
                    }
                }
                .chartXScale(domain: isNumeric ? .automatic(includesZero: model.vary == "vehicle_age") : .automatic)
                .frame(height: 190)
                .environment(\.layoutDirection, .leftToRight)

                Text(tr("profile.note")).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

/// One quiet line under the results: what the number means. Verified accuracy lives on the Model screen.
struct PredictFootnote: View {
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
                .padding(.top, 1)
            Text(tr("predict.footnote"))
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 6)
    }
}
