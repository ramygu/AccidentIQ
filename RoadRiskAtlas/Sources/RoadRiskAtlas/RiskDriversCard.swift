import SwiftUI

/// Diverging bar chart of the per-group counterfactual effects returned with each prediction.
/// Bars to the right raise the chance of a severe outcome versus a typical recorded collision;
/// bars to the left lower it. Hue encodes direction only (severity palette), chrome stays white.
struct RiskDriversCard: View {
    let drivers: RiskDrivers
    /// The method note under the chart; screens with their own footnote leave it out.
    var showsNote = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let maxRows = 5
    /// Room kept beside a bar for "+13.1".
    private static let figureWidth: CGFloat = 38
    private static let negligible = 0.0005

    private struct Row: Identifiable {
        let group: String
        let points: Double
        var id: String { group }
    }

    private var rows: [Row] {
        drivers.drivers
            .map { Row(group: $0.group, points: $0.effectSevere * 100) }
            .filter { abs($0.points) >= Self.negligible * 100 }
            .sorted { abs($0.points) > abs($1.points) }
            .prefix(Self.maxRows)
            .map { $0 }
    }

    var body: some View {
        let rows = self.rows
        let reach = max(1.0, rows.map { abs($0.points) }.max() ?? 1)
        let typical = drivers.typicalSevere

        GlassSection(
            title: tr("drivers.title"),
            subtitle: String(format: tr("drivers.subtitle"), Fmt.percent(typical, digits: typical < 0.1 ? 1 : 0))
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if rows.isEmpty {
                    Text(tr("drivers.none"))
                        .font(Theme.Typeface.body)
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    chart(rows: rows, reach: reach)
                    legend
                }

                if showsNote {
                    Text(tr("drivers.note"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func chart(rows: [Row], reach: Double) -> some View {
        VStack(spacing: 7) {
            ForEach(rows) { row in
                driverRow(row, reach: reach)
            }
        }
        .padding(.vertical, 2)
        .animation(reduceMotion ? nil : ResultMotion.value, value: rows.map(\.points))
    }

    /// Label column, then a diverging track with the zero line in the middle.
    private func driverRow(_ row: Row, reach: Double) -> some View {
        let raises = row.points >= 0
        let color = raises ? Theme.red : Theme.green
        return HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: Self.icon(row.group))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
                    .frame(width: 16)
                Text(tr("driver." + row.group))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(width: 150, alignment: .leading)

            GeometryReader { geo in
                let half = geo.size.width / 2
                // The longest bar stops short of the track's end, so its figure never touches it.
                let length = max(3, (half - Self.figureWidth - 6) * min(1, abs(row.points) / reach))
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fillSubtle).frame(height: 8)
                    Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: 18).offset(x: half - 0.5)
                    Capsule()
                        .fill(LinearGradient(colors: [color.opacity(0.75), color],
                                             startPoint: raises ? .leading : .trailing,
                                             endPoint: raises ? .trailing : .leading))
                        .frame(width: length, height: 8)
                        .offset(x: raises ? half : half - length)
                    Text(String(format: "%+.1f", row.points))
                        .font(Theme.Typeface.metric(10.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize()
                        .frame(width: Self.figureWidth, alignment: raises ? .leading : .trailing)
                        .offset(x: raises ? half + length + 6 : half - length - 6 - Self.figureWidth)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 22)
            .environment(\.layoutDirection, .leftToRight)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("driver." + row.group))
        .accessibilityValue(String(format: "%+.1f %@", row.points, tr("drivers.pts")))
    }

    static func icon(_ group: String) -> String {
        switch group {
        case "road_user": return "figure.walk"
        case "protection": return "shield.lefthalf.filled"
        case "airbag": return "balloon"
        case "ejection": return "figure.fall"
        case "rollover": return "arrow.triangle.2.circlepath"
        case "collision": return "car.side.rear.and.collision.and.car.side.front"
        case "speed": return "speedometer"
        case "time": return "clock"
        case "light": return "sun.max"
        case "weather": return "cloud.rain"
        case "road": return "road.lanes"
        case "area": return "map"
        case "person": return "person.2"
        case "vehicle_age": return "calendar.badge.clock"
        default: return "circle"
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            legendItem(color: Theme.green, text: tr("drivers.lowers"))
            legendItem(color: Theme.red, text: tr("drivers.raises"))
            Spacer()
            Text(tr("drivers.unit"))
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.inkTertiary)
        }
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text).font(Theme.Typeface.caption).foregroundStyle(Theme.inkSecondary)
        }
    }
}
