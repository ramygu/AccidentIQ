import SwiftUI

/// Monochrome rounded-square icon tile, as in System Settings. On the white selection lens
/// it inverts to a black tile with a white glyph. `tint` is for data meaning only (severity).
struct GlyphTile: View {
    let icon: String
    var size: CGFloat = 28
    /// Black tile with a white glyph, for use on the white selection lens.
    var inverted = false
    var highlighted = false
    var tint: Color? = nil
    var circular = false

    var body: some View {
        let shape = circular
            ? AnyShape(Circle())
            : AnyShape(RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
        let base = tint ?? .white

        // Flat tint, no rim or gradient: the glass around it already supplies the depth.
        Image(systemName: icon)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: (size * 0.44).rounded(), weight: .semibold))
            .foregroundStyle(inverted ? Color.white : (tint ?? Theme.ink.opacity(highlighted ? 1 : 0.84)))
            .frame(width: size, height: size)
            .background {
                if inverted {
                    shape.fill(Color.black.opacity(0.86))
                } else {
                    shape.fill(base.opacity(highlighted ? 0.16 : 0.09))
                }
            }
            .accessibilityHidden(true)
    }
}

/// One headline metric in its own glass tile. Tiles sit side by side in a `MetricRow`:
/// a quiet label, the figure, a one-line note, and a small visual that says what the
/// figure means (a rule, model against baseline, or the trend behind it).
struct GlassKPITile: View {
    enum Visual {
        case none
        /// A 0...1 value drawn as a thin rule.
        case progress(Double)
        /// The figure against what a naive rule would score, both on one 0...1 scale.
        case baseline(value: Double, reference: Double, label: String)
        /// The yearly series behind the figure, normalised to 0...1 (see `AppState.normalizedTrend`).
        case trend([CGPoint], Color)
    }

    let title: String
    let value: String
    let subtitle: String
    let icon: String
    var visual: Visual = .none

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.inkTertiary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Text(value)
                .font(Theme.Typeface.metric(34, weight: .semibold))
                .latinTracking(-0.9)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
                .padding(.top, 10)

            Text(subtitle)
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 3)

            Spacer(minLength: 0)

            visualView
                .padding(.top, 14)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 17)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .nativeLiquidGlass(variant: .regular, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var visualView: some View {
        switch visual {
        case .none:
            EmptyView()
        case .progress(let fraction):
            Self.bar(fraction, fill: Color.white.opacity(0.9))
        case .baseline(let value, let reference, let label):
            VStack(alignment: .leading, spacing: 5) {
                Self.bar(value, fill: Color.white.opacity(0.92))
                Self.bar(reference, fill: Color.white.opacity(0.30))
                Text(label)
                    .font(Theme.Typeface.metric(10.5, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1)
                    .padding(.top, 1)
            }
        case .trend(let points, let color):
            TrendSparkline(points: points, color: color)
                .frame(height: 30)
        }
    }

    /// A 3 pt rule on a faint track; always fills left to right, like the charts.
    private static func bar(_ fraction: Double, fill: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fill)
                Capsule()
                    .fill(fill)
                    .frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 3)
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// A horizontal hairline that separates sections inside one glass card.
struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 0.75)
            .accessibilityHidden(true)
    }
}

/// A vertical hairline between cells of a flat strip inside a card.
struct VerticalHairline: View {
    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(width: 0.75)
            .padding(.vertical, 2)
            .accessibilityHidden(true)
    }
}

/// A row of separate `GlassKPITile` lenses with equal heights.
struct MetricRow<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        // No GlassEffectContainer here: it renders background lenses above their content,
        // which blurs the figures. Each tile keeps its own lens behind its text.
        HStack(alignment: .top, spacing: 12) { content() }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
    }
}

/// Interactive Segmented Control with fluid morphing active lens.
struct LiquidGlassSegmentedPicker<SelectionValue: Hashable & Sendable>: View {
    struct Option: Identifiable {
        let value: SelectionValue
        let title: String
        var icon: String? = nil
        var id: SelectionValue { value }
    }

    @Binding var selection: SelectionValue
    let options: [Option]
    var tint: Color = .white

    @State private var hoveredValue: SelectionValue?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    private var selectedIndex: Int {
        options.firstIndex(where: { $0.value == selection }) ?? 0
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                let isHovered = hoveredValue == option.value
                Button {
                    guard selection != option.value else { return }
                    selection = option.value
                } label: {
                    HStack(spacing: 5) {
                        if let icon = option.icon {
                            Image(systemName: icon)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(option.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(isSelected ? Color.black : Color.white.opacity(isHovered ? 0.95 : 0.66))
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity((isHovered && !isSelected) ? 0.07 : 0.0))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .onHover { hovering in
                    hoveredValue = hovering ? option.value : (hoveredValue == option.value ? nil : hoveredValue)
                }
            }
        }
        .background {
            GeometryReader { geo in
                let count = max(options.count, 1)
                let spacing: CGFloat = 3
                let itemW = max(0, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
                let visualIndex = (layoutDirection == .rightToLeft) ? (count - 1 - selectedIndex) : selectedIndex
                // The active segment is a solid white lens: the secondary color marks selection.
                Capsule()
                    .fill(Color.white.opacity(0.94))
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    .frame(width: itemW, height: geo.size.height)
                    .offset(x: CGFloat(visualIndex) * (itemW + spacing))
                    .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: selectedIndex)
            }
            .environment(\.layoutDirection, .leftToRight)
            .allowsHitTesting(false)
        }
        .padding(3.5)
        .nativeLiquidGlass(variant: .clear, in: Capsule())
    }
}

/// Interactive Liquid Glass search and filter bar with pointer hover response and animated clear button.
struct LiquidGlassSearchBar: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isFocused || !text.isEmpty ? .white : Theme.textSecondary)
            TextField(
                "",
                text: $text,
                prompt: Text(placeholder).foregroundStyle(Color.white.opacity(0.48))
            )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .focused($isFocused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("search.clear"))
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // A subtle recessed pill inside the glass panel with a delicate hairline rim.
        .background(Capsule().fill(Color.white.opacity(isFocused ? 0.11 : (isHovered ? 0.085 : 0.06))))
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isFocused ? 0.30 : 0.14),
                            Color.white.opacity(isFocused ? 0.14 : 0.04)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        )
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : Theme.quickSpring, value: text.isEmpty)
        .animation(reduceMotion ? nil : Theme.quickSpring, value: isFocused)
        .animation(reduceMotion ? nil : Theme.quickSpring, value: isHovered)
    }
}

/// Grouped-form section header (sentence case, secondary ink), as in macOS System Settings.
struct SectionLabel: View {
    let text: String
    var icon: String?
    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.inkTertiary)
            }
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// A glass metric tile. Monochrome; the tint argument is kept for source compatibility.
struct StatTile: View {
    let title: String
    let value: String
    var subtitle: String?
    var tint: Color = .white
    var icon: String?

    var body: some View {
        GlassCard(padding: 14, radius: 18, variant: .regular) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let icon {
                        Image(systemName: icon)
                            .foregroundStyle(Theme.inkSecondary)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(title)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                Text(value)
                    .font(Theme.Typeface.metric(26))
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A compact monochrome glass badge.
struct Chip: View {
    let text: String
    var tint: Color = .white
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .foregroundStyle(.white.opacity(0.92))
        .nativeLiquidGlass(variant: .clear, in: Capsule())
    }
}

/// A single native glass surface keeps the circular rim and foreground symbol crisp.
struct GlassIconButton: View {
    let icon: String
    var help: String = ""
    var tint: Color? = nil
    var size: CGFloat = 36
    /// Toggle buttons: on shows the app's solid white selection lens with a black glyph.
    var isOn: Bool? = nil
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var label: some View {
        Image(systemName: icon)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: (size * 0.37).rounded(), weight: .semibold))
            .foregroundStyle(isOn == true ? Color.black : .white)
            .frame(width: size, height: size)
            .background {
                if isOn == true { Circle().fill(Color.white.opacity(0.92)) }
            }
            .contentShape(Circle())
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isOn)
    }

    @available(macOS 26.0, *)
    private var glass: Glass {
        Glass.regular.interactive(!reduceMotion)
    }

    var body: some View {
        Button(action: action) {
            if #available(macOS 26.0, *), !reduceTransparency, !Theme.forceOpaqueGlass {
                label.glassEffect(glass, in: Circle())
            } else {
                label.nativeLiquidGlass(variant: .regular, in: Circle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help.isEmpty ? icon : help)
        .accessibilityAddTraits(isOn == true ? .isSelected : [])
        .help(help)
    }
}

/// Solid white capsule with black text: the one prominent action per surface.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = .white
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 15)
            .padding(.vertical, 7.5)
            .foregroundStyle(Color.black)
            .background(
                Capsule()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.78 : (hovering ? 1.0 : 0.92)))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.6), lineWidth: 0.5)
                    .allowsHitTesting(false)
            )
            .shadow(color: Color.white.opacity(hovering ? 0.18 : 0.0), radius: 10)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : Theme.quickSpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : Theme.quickSpring, value: hovering)
            .onHover { hovering = $0 }
    }
}

/// Clear glass capsule with white text for secondary actions.
struct SecondaryButtonStyle: ButtonStyle {
    var tint: Color? = nil
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .foregroundStyle(.white.opacity(hovering ? 1.0 : 0.88))
            .nativeLiquidGlass(variant: .clear, interactive: true, in: Capsule())
            .overlay {
                Capsule()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.12 : (hovering ? 0.06 : 0)))
                    .allowsHitTesting(false)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : Theme.quickSpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : Theme.quickSpring, value: hovering)
            .onHover { hovering = $0 }
    }
}
