import SwiftUI
import AppKit

/// Floating Liquid Glass timeline: play/pause, the shared year slider, and the selected year.
struct TimeBar: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 16) {
            PlayPauseButton(isPlaying: app.isPlaying) { app.isPlaying.toggle() }

            YearSlider(years: app.years, index: app.yearIndex, label: tr("globe.year")) { newIndex in
                if app.isPlaying { app.isPlaying = false }
                app.yearIndex = newIndex
            }
            .frame(height: 46)

            Text(String(app.year))
                .font(Theme.Typeface.metric(30, weight: .semibold))
                .latinTracking(-0.6)
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: Double(app.year)))
                .animation(.snappy(duration: 0.25), value: app.year)
                .frame(width: 86, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(.leading, 10)
        .padding(.trailing, 24)
        .padding(.vertical, 10)
        .nativeLiquidGlass(variant: .regular, in: Capsule())
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct PlayPauseButton: View {
    let isPlaying: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isPlaying ? Color.black : Color.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .background {
                    if isPlaying {
                        Circle().fill(Color.white.opacity(0.94))
                    } else {
                        Circle().fill(Color.white.opacity(hovering ? 0.08 : 0))
                            .nativeLiquidGlass(variant: .clear, interactive: true, in: Circle())
                    }
                }
                .contentShape(Circle())
                .scaleEffect(hovering && !reduceMotion ? 1.04 : 1)
                .animation(reduceMotion ? nil : Theme.quickSpring, value: hovering)
                .animation(reduceMotion ? nil : Theme.fluidSpring, value: isPlaying)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(tr("globe.play"))
        .accessibilityLabel(tr("globe.play"))
        .accessibilityValue(isPlaying ? tr("globe.playing") : tr("globe.paused"))
    }
}

/// Year slider shared by the globe and the comparison screen, drawn like a ruler: a tick
/// for every year at equal spacing, taller ticks at the five-year marks, and a label under
/// each five-year mark only, all in one style. The chosen year is read from the large figure
/// beside the slider. Drag or click to pick; the capsule thumb turns into a glass lens while
/// dragging.
struct YearSlider: View {
    let years: [Int]
    let index: Int
    /// Spoken name of the control.
    let label: String
    let onChange: (Int) -> Void

    @State private var dragging = false
    @State private var hoverIndex: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let inset: CGFloat = 16
    private static let trackY: CGFloat = 12
    private static let trackHeight: CGFloat = 5
    private static let tickTop: CGFloat = 21
    private static let labelY: CGFloat = 38
    private static let labelEvery = 5

    var body: some View {
        GeometryReader { geo in
            let count = max(years.count, 2)
            let width = max(geo.size.width - Self.inset * 2, 1)
            let step = width / CGFloat(count - 1)
            let x = { (i: Int) -> CGFloat in Self.inset + CGFloat(i) * step }
            let thumbX = x(min(max(index, 0), count - 1))
            let indexAt = { (px: CGFloat) -> Int in max(0, min(count - 1, Int(((px - Self.inset) / step).rounded()))) }

            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: width, height: Self.trackHeight)
                    .offset(x: Self.inset, y: Self.trackY - Self.trackHeight / 2)
                Capsule()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: max(Self.trackHeight, thumbX - Self.inset), height: Self.trackHeight)
                    .offset(x: Self.inset, y: Self.trackY - Self.trackHeight / 2)

                ForEach(years.indices, id: \.self) { i in
                    let major = years[i] % Self.labelEvery == 0
                    let passed = i <= index
                    let hovered = i == hoverIndex && !dragging
                    Capsule()
                        .fill(Color.white.opacity(hovered ? 0.95 : (passed ? 0.62 : (major ? 0.36 : 0.16))))
                        .frame(width: major ? 1.5 : 1, height: major ? 8 : 4)
                        .offset(x: x(i) - (major ? 0.75 : 0.5), y: Self.tickTop)
                    if major {
                        Text(String(years[i]))
                            .font(Theme.Typeface.metric(10.5, weight: .medium))
                            .foregroundStyle(Theme.inkTertiary)
                            .fixedSize()
                            .position(x: x(i), y: Self.labelY)
                    }
                }

                thumb
                    .position(x: thumbX, y: Self.trackY)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): hoverIndex = indexAt(location.x)
                case .ended: hoverIndex = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !dragging { dragging = true }
                        let next = indexAt(value.location.x)
                        if next != index {
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                            onChange(next)
                        }
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(dragging || reduceMotion ? nil : .snappy(duration: 0.25), value: index)
            .help(hoverIndex.flatMap { years.indices.contains($0) ? String(years[$0]) : nil } ?? label)
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(years.indices.contains(index) ? String(years[index]) : "")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if index < years.count - 1 { onChange(index + 1) }
            case .decrement: if index > 0 { onChange(index - 1) }
            @unknown default: break
            }
        }
    }

    /// A white capsule knob, as in system sliders; a clear glass lens while dragging.
    @ViewBuilder
    private var thumb: some View {
        let size = dragging ? CGSize(width: 38, height: 24) : CGSize(width: 28, height: 18)
        ZStack {
            if dragging {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .nativeLiquidGlass(variant: .clear, tint: .white.opacity(0.18), interactive: true, in: Capsule())
            } else {
                Capsule()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: dragging)
        .allowsHitTesting(false)
    }
}
