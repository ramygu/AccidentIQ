import SwiftUI

/// The same crash with one thing changed, and the model's chance of a serious or fatal injury then.
struct WhatIf: Identifiable, Equatable {
    /// Localisation key suffix ("video.whatif.noBelt").
    let id: String
    let icon: String
    /// Model inputs that differ from the clip's; numbers are passed as their digits.
    let changes: [String: String]
    /// The speed limit named in the title, if the change is one.
    var speed: Int? = nil

    var title: String {
        let text = tr("video.whatif.\(id)")
        return speed.map { String(format: text, ltrIsolated("\($0) mph")) } ?? text
    }

    /// Changes smaller than a tenth of the current chance are left out: they say nothing.
    static let minimumRelativeChange = 0.1
    static let maxShown = 4
    private static let fastRoad = 45
    private static let speedStep = 20
    private static let walkingStreet = 25

    /// What could have been different in this crash, the most telling first.
    @MainActor
    static func candidates(values: [String: String], numbers: [String: Int]) -> [WhatIf] {
        let kind = PredictorModel.kind(of: values["road_user"] ?? "car")
        let limit = numbers["speed_limit"] ?? 35
        var out: [WhatIf] = []

        switch (kind, values["protection"]) {
        case (.enclosed, "belt"):
            out.append(WhatIf(id: "noBelt", icon: "shield.slash.fill", changes: ["protection": "none"]))
        case (.enclosed, "none"):
            out.append(WhatIf(id: "belt", icon: "shield.lefthalf.filled", changes: ["protection": "belt"]))
        case (.motorcycle, "helmet"):
            out.append(WhatIf(id: "noHelmet", icon: "shield.slash.fill", changes: ["protection": "no_helmet"]))
        case (.motorcycle, "no_helmet"):
            out.append(WhatIf(id: "helmet", icon: "shield.lefthalf.filled", changes: ["protection": "helmet"]))
        default: break
        }

        // A slower road, and for a slow one a faster road. People on foot: a 25 mph street.
        let slower = kind == .enclosed ? limit - speedStep : walkingStreet
        if kind == .enclosed ? limit >= fastRoad : limit > walkingStreet {
            out.append(WhatIf(id: "speedLimit", icon: "speedometer", changes: ["speed_limit": String(slower)], speed: slower))
        } else {
            let faster = limit + speedStep
            out.append(WhatIf(id: "speedLimit", icon: "speedometer", changes: ["speed_limit": String(faster)], speed: faster))
        }

        if values["light"]?.hasPrefix("dark") == true {
            out.append(WhatIf(id: "daylight", icon: "sun.max.fill", changes: ["light": "daylight", "hour": "12"]))
        } else {
            out.append(WhatIf(id: "darkRoad", icon: "moon.fill", changes: ["light": "dark_unlit", "hour": "1"]))
        }

        switch values["counterpart"] {
        case "heavy": out.append(WhatIf(id: "withCar", icon: "car.fill", changes: ["counterpart": "car"]))
        case "car", "light_truck", "motorcycle":
            out.append(WhatIf(id: "withTruck", icon: "truck.box.fill", changes: ["counterpart": "heavy"]))
        default: break
        }
        if kind == .enclosed, values["rollover"] == "no" {
            out.append(WhatIf(id: "rollover", icon: "arrow.triangle.2.circlepath", changes: ["rollover": "yes"]))
        }
        if values["age_group"] != "75_plus" {
            out.append(WhatIf(id: "older", icon: "figure.walk.motion", changes: ["age_group": "75_plus"]))
        }
        return out
    }

    /// Keeps the ones that change the answer noticeably, up to four.
    static func telling(_ all: [WhatIfResult], now: Double) -> [WhatIfResult] {
        Array(all.filter { abs($0.severe - now) >= max(now, 1e-9) * minimumRelativeChange }.prefix(maxShown))
    }
}

struct WhatIfResult: Identifiable, Equatable {
    let change: WhatIf
    let severe: Double
    var id: String { change.id }
}

/// Four tiles at most: one change each, the chance it leads to, and both on the same scale.
struct WhatIfSection: View {
    let results: [WhatIfResult]
    let now: Double

    private static let spacing: CGFloat = 12

    var body: some View {
        // One scale for every tile, so their bars compare.
        let top = max(results.map(\.severe).max() ?? now, now) * 1.08

        GlassSection(title: tr("video.whatif.title"),
                     subtitle: String(format: tr("video.whatif.subtitle"), ltrIsolated(WhatIfTile.percent(now))),
                     padding: Self.spacing) {
            Grid(horizontalSpacing: Self.spacing, verticalSpacing: Self.spacing) {
                ForEach(Array(stride(from: 0, to: results.count, by: 2)), id: \.self) { start in
                    GridRow {
                        ForEach(results[start..<min(start + 2, results.count)]) { result in
                            WhatIfTile(result: result, now: now, top: top)
                                .gridCellColumns(start + 1 == results.count ? 2 : 1)
                        }
                    }
                }
            }
        }
    }
}

private struct WhatIfTile: View {
    let result: WhatIfResult
    let now: Double
    let top: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func percent(_ value: Double) -> String { Fmt.percent(value, digits: value < 0.1 ? 1 : 0) }

    private var raises: Bool { result.severe >= now }
    private var color: Color { raises ? Theme.red : Theme.green }

    private var points: String {
        let value = abs(result.severe - now) * 100
        return ltrIsolated((raises ? "+" : "−") + Fmt.number(value, digits: value >= 10 ? 0 : 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: result.change.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(width: 18)
                Text(result.change.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink.opacity(0.92))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.percent(result.severe))
                    .font(Theme.Typeface.metric(27, weight: .semibold))
                    .latinTracking(-0.6)
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: result.severe))
                Text(String(format: tr("video.verdict.pts"), points))
                    .font(Theme.Typeface.metric(12, weight: .bold))
                    .foregroundStyle(color)
                Spacer(minLength: 0)
            }
            bar
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Concentric with the section's lens: its radius minus the padding.
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card - 12, style: .continuous).fill(Color.white.opacity(0.055)))
        .animation(reduceMotion ? nil : ResultMotion.value, value: result.severe)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(result.change.title)
        .accessibilityValue(Self.percent(result.severe))
    }

    /// The chance after the change, with a white tick where this crash stands now.
    private var bar: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.09)).frame(height: 5)
                Capsule().fill(color).frame(width: max(5, width * result.severe / top), height: 5)
                Capsule().fill(Color.white).frame(width: 2.5, height: 12)
                    .offset(x: min(width - 2.5, max(0, width * now / top - 1.25)))
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
    }
}
