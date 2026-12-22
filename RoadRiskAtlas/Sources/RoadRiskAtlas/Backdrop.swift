import SwiftUI
import AppKit

/// Pure black canvas behind every screen, matching the globe. No light pools or texture:
/// Liquid Glass keeps its own rims and specular edges on black, and glass magnifies grain.
struct ScreenBackground: View {
    var body: some View {
        Color.black
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The map's color ramp with its scale labels and an optional world marker.
struct LegendBar: View {
    let scale: MetricScale
    /// A value placed on the ramp as a white tick, for example the world average.
    var marker: Double? = nil
    var markerText: String? = nil

    private static let barHeight: CGFloat = 8
    private static let tickSize = CGSize(width: 3, height: 14)
    private static let labelWidth: CGFloat = 44

    /// Centre of a label frame: the first and last are pinned to the bar's ends.
    private static func labelX(_ position: Double, index: Int, count: Int, width: CGFloat) -> CGFloat {
        if index == 0 { return labelWidth / 2 }
        if index == count - 1 { return width - labelWidth / 2 }
        return min(max(width * CGFloat(position), labelWidth / 2), width - labelWidth / 2)
    }

    var body: some View {
        let ticks = scale.legendTicks()
        VStack(alignment: .leading, spacing: 6) {
            VStack(spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        LinearGradient(stops: stride(from: 0.0, through: 1.0, by: 0.1).map {
                            .init(color: scale.ramp.color(at: $0).color, location: $0)
                        }, startPoint: .leading, endPoint: .trailing)
                            .frame(height: Self.barHeight)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().fill(
                                    LinearGradient(colors: [Color.white.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom)
                                )
                            )
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))

                        if let marker {
                            let x = geo.size.width * CGFloat(scale.normalized(marker))
                            Capsule()
                                .fill(Color.white)
                                .frame(width: Self.tickSize.width, height: Self.tickSize.height)
                                .shadow(color: .black.opacity(0.55), radius: 2, y: 0.5)
                                .offset(x: min(max(x - Self.tickSize.width / 2, 0), geo.size.width - Self.tickSize.width))
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: Self.tickSize.height)

                // Each label sits under the colour it names; the ends stay inside the bar.
                GeometryReader { geo in
                    ForEach(Array(ticks.enumerated()), id: \.offset) { i, tick in
                        Text(tick.label)
                            .font(Theme.Typeface.metric(10, weight: .medium))
                            .foregroundStyle(Theme.inkTertiary)
                            .fixedSize()
                            .frame(width: Self.labelWidth,
                                   alignment: i == 0 ? .leading : (i == ticks.count - 1 ? .trailing : .center))
                            .position(x: Self.labelX(tick.position, index: i, count: ticks.count, width: geo.size.width),
                                      y: 6)
                    }
                }
                .frame(height: 12)
            }
            .environment(\.layoutDirection, .leftToRight)

            if marker != nil, let markerText {
                HStack(spacing: 6) {
                    Capsule()
                        .fill(Color.white)
                        .frame(width: Self.tickSize.width, height: 10)
                    Text(markerText)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
