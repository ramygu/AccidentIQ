import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

// MARK: - Design System
//
// Black is the primary canvas, white is the secondary (ink) color. Every piece of
// interface chrome is monochrome. Hue is reserved for data: charts, severity, the globe.

enum Theme {
    // Canvas
    static let background = Color.black
    static let graphite = Color(hex: 0x0E0E10)
    static let surface = Color(hex: 0x1A1A1D)

    // Monochrome ink for UI chrome
    static let ink = Color.white
    static let inkSecondary = Color.white.opacity(0.68)
    static let inkTertiary = Color.white.opacity(0.52)
    static let inkQuaternary = Color.white.opacity(0.22)
    static let textSecondary = inkSecondary
    static let hairline = Color.white.opacity(0.10)
    static let fillSubtle = Color.white.opacity(0.045)
    static let fill = Color.white.opacity(0.08)
    static let fillStrong = Color.white.opacity(0.15)

    // Data palette: charts, severity, map layers. Do not use for chrome.
    static let cyan = Color(hex: 0x4CC9F0)
    static let blue = Color(hex: 0x4895EF)
    static let violet = Color(hex: 0x7B61FF)
    static let pink = Color(hex: 0xF72585)
    static let green = Color(hex: 0x2EE6A6)
    static let amber = Color(hex: 0xFFB703)
    static let red = Color(hex: 0xFF4D6D)

    static let accent = LinearGradient(colors: [.white, Color.white.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let hot = LinearGradient(colors: [amber, red, pink], startPoint: .leading, endPoint: .trailing)

    static let quickSpring = Animation.spring(response: 0.18, dampingFraction: 0.86)
    static let fluidSpring = Animation.spring(response: 0.32, dampingFraction: 0.84)

    /// Debug/snapshot switch: render glass with the opaque accessibility fallback so
    /// in-process captures (which cannot sample the window server backdrop) stay legible.
    static let forceOpaqueGlass = ProcessInfo.processInfo.environment["RRA_OPAQUE_GLASS"] == "1"

    static func severity(_ cls: String) -> Color {
        switch cls {
        case "Fatal": return red
        case "Serious": return amber
        case "Minor": return blue
        default: return green
        }
    }

    /// Concentric corner radii: inner radius = outer radius - padding.
    enum Radius {
        static let hero: CGFloat = 30
        static let card: CGFloat = 24
        static let tile: CGFloat = 22
        static let inner: CGFloat = 14
        static let control: CGFloat = 12
        static let row: CGFloat = 12
    }

    enum Spacing {
        /// Between sections on a screen: wider than inside a section, so groups read apart.
        static let section: CGFloat = 26
        /// From a section title down to its glass lens.
        static let header: CGFloat = 9
        static let card: CGFloat = 20
        static let gutter: CGFloat = 28
        /// Section titles line up with the text inside the lens, not with its rim.
        static let headerInset: CGFloat = 6
    }

    /// SF Pro for words, SF Pro Rounded only for numerals, mirroring Apple's own dashboards.
    enum Typeface {
        static let display = Font.system(size: 30, weight: .bold)
        static let sectionTitle = Font.system(size: 16, weight: .semibold)
        static let title = Font.system(size: 17, weight: .semibold)
        static let headline = Font.system(size: 13, weight: .semibold)
        static let body = Font.system(size: 13)
        static let callout = Font.system(size: 12, weight: .medium)
        static let caption = Font.system(size: 11, weight: .medium)
        static let eyebrow = Font.system(size: 10.5, weight: .semibold)

        /// Numbers: SF Pro Rounded for large readouts (as in Health and Fitness), SF Pro with
        /// tabular digits for everything smaller, so words and figures share one family.
        static func metric(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
            size >= 20
                ? .system(size: size, weight: weight, design: .rounded).monospacedDigit()
                : .system(size: size, weight: weight).monospacedDigit()
        }
    }
}

// MARK: - Native Apple Liquid Glass Primitives

enum LiquidGlassVariant: Sendable {
    case regular
    case clear
}

/// Wraps grouped glass elements in Apple's native `GlassEffectContainer` so adjacent glass lenses morph fluidly.
struct AdaptiveGlassContainer<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// A native glass lens behind crisp content. Never paint an opaque fill over the lens:
/// the system material provides the blur, optical edges and adaptive contrast.
private struct NativeLiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let variant: LiquidGlassVariant
    let tint: Color?
    let interactive: Bool
    let shape: S

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    @available(macOS 26.0, *)
    private var resolvedGlass: Glass {
        let baseGlass: Glass = variant == .regular ? .regular : .clear
        return baseGlass.tint(tint).interactive(interactive && !reduceMotion)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency || Theme.forceOpaqueGlass {
            content
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
                .background {
                    // Keep selection and prominence visible even when translucency is off.
                    shape.fill(variant == .regular ? Theme.surface : Theme.graphite)
                    shape.fill((tint ?? .clear).opacity(0.35))
                }
                .overlay(
                    shape.strokeBorder(Color.white.opacity(contrast == .increased ? 0.60 : 0.16), lineWidth: 1)
                        .allowsHitTesting(false)
                )
        } else if #available(macOS 26.0, *) {
            content
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
                .background {
                    shape.fill(.clear)
                        .glassEffect(resolvedGlass, in: shape)
                }
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(Color.white.opacity(0.50), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            content
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
                .background {
                    ZStack {
                        shape.fill(variant == .regular ? AnyShapeStyle(.thinMaterial) : AnyShapeStyle(.ultraThinMaterial))
                        shape.fill((tint ?? .clear).opacity(0.18))
                    }
                }
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(contrast == .increased ? 0.60 : 0.30), Color.white.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
                    .allowsHitTesting(false)
                )
        }
    }
}

extension View {
    /// Uses native Liquid Glass on macOS 26+, with a translucent material fallback.
    func nativeLiquidGlass<S: InsettableShape>(
        variant: LiquidGlassVariant = .regular,
        tint: Color? = nil,
        interactive: Bool = false,
        in shape: S
    ) -> some View {
        modifier(NativeLiquidGlassModifier(variant: variant, tint: tint, interactive: interactive, shape: shape))
    }

    /// Associates a glass element with an ID and namespace for fluid Liquid Glass morphing (`glassEffectID` + `.matchedGeometry`).
    @ViewBuilder
    func nativeGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            self
                .glassEffectID(id, in: namespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            self.matchedGeometryEffect(id: id, in: namespace)
        }
    }

    /// Unifies adjacent glass controls into a single continuous Liquid Glass lens (`glassEffectUnion`).
    @ViewBuilder
    func nativeGlassUnion<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffectUnion(id: id, namespace: namespace)
        } else {
            self
        }
    }

    /// Applies Apple's native `.materialize` glass transition when views appear or disappear.
    @ViewBuilder
    func nativeGlassMaterialize() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffectTransition(.materialize)
        } else {
            self
        }
    }

    /// Monochrome button styling. Prominent buttons are solid white with black text;
    /// secondary buttons are clear glass with white text. Hue is never used for chrome.
    @ViewBuilder
    func nativeGlassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        if prominent {
            self.buttonStyle(PrimaryButtonStyle())
        } else {
            self.buttonStyle(SecondaryButtonStyle())
        }
    }
}

// MARK: - Reusable Liquid Glass Containers & Controls

/// Primary floating Liquid Glass panel used for functional control layers above the canvas.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = 18
    var radius: CGFloat = Theme.Radius.card
    var variant: LiquidGlassVariant = .regular
    var tint: Color? = nil
    var interactive: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .padding(padding)
            .nativeLiquidGlass(
                variant: variant,
                tint: tint,
                interactive: interactive,
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
    }
}

/// Screen title row: large SF Pro title, optional secondary line, trailing actions.
struct ScreenHeader<Subtitle: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var subtitle: () -> Subtitle
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(Theme.Typeface.display)
                    .latinTracking(-0.6)
                    .foregroundStyle(Theme.ink)
                subtitle()
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, Theme.Spacing.headerInset)
        .padding(.bottom, 4)
    }
}

// MARK: - Sections

/// A section title set on the canvas above its glass lens, as in Apple's grouped layouts.
/// The lens then holds only content, so titles never compete with charts for space.
struct SectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleLines = 2
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                // Wrap rather than truncate when a long title meets a trailing control.
                Text(title)
                    .font(Theme.Typeface.sectionTitle)
                    .latinTracking(-0.2)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(subtitleLines)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            trailing()
                .fixedSize()
        }
        .frame(minHeight: 32, alignment: .bottom)
        .padding(.horizontal, Theme.Spacing.headerInset)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A titled section: the header on the canvas, the content in one Liquid Glass lens.
/// Inside a `pair`, the lens stretches so both sections end on the same line.
struct GlassSection<Trailing: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleLines = 2
    var padding: CGFloat = Theme.Spacing.card
    var variant: LiquidGlassVariant = .clear
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.header) {
            SectionHeader(title: title, subtitle: subtitle, subtitleLines: subtitleLines, trailing: trailing)
            GlassCard(padding: padding, radius: Theme.Radius.card, variant: variant) {
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

extension GlassSection where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, subtitleLines: Int = 2, padding: CGFloat = Theme.Spacing.card,
         variant: LiquidGlassVariant = .clear, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, subtitleLines: subtitleLines, padding: padding, variant: variant,
                  trailing: { EmptyView() }, content: content)
    }
}

/// One row of a list inside a glass lens: a plain symbol or number, a title with an optional
/// detail line, and trailing content. Rows are separated by `ListDivider`s.
struct ListRow<Trailing: View>: View {
    var icon: String? = nil
    var number: Int? = nil
    let title: String
    var detail: String? = nil
    var selectableDetail = false
    @ViewBuilder var trailing: () -> Trailing

    /// Symbol or number column; dividers start after it so they line up with the titles.
    static var leadingColumn: CGFloat { 22 }
    static var leadingSpacing: CGFloat { 12 }
    static var textInset: CGFloat { leadingColumn + leadingSpacing }

    var body: some View {
        HStack(alignment: detail == nil ? .center : .top, spacing: Self.leadingSpacing) {
            Group {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.inkSecondary)
                        .symbolRenderingMode(.monochrome)
                } else if let number {
                    Text("\(number)")
                        .font(Theme.Typeface.metric(12, weight: .semibold))
                        .foregroundStyle(Theme.inkTertiary)
                }
            }
            .frame(width: Self.leadingColumn, height: 18)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    let text = Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.inkSecondary)
                    if selectableDetail {
                        text.fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    } else {
                        text.fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

extension ListRow where Trailing == EmptyView {
    init(icon: String? = nil, number: Int? = nil, title: String, detail: String? = nil, selectableDetail: Bool = false) {
        self.init(icon: icon, number: number, title: title, detail: detail, selectableDetail: selectableDetail) {
            EmptyView()
        }
    }
}

/// Hairline between `ListRow`s, starting at the row titles.
struct ListDivider: View {
    var inset: CGFloat = ListRow<EmptyView>.textInset

    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 0.75)
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

/// A quiet inline figure for section headers and lens tops: caption above, value below.
struct InlineStat: View {
    let title: String
    let value: String
    var dot: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
            HStack(spacing: 5) {
                if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                Text(value)
                    .font(Theme.Typeface.metric(13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Letter-spacing for Latin text only. Tracking Arabic breaks its joins and word rhythm.
private struct LatinTracking: ViewModifier {
    let amount: CGFloat
    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        content.tracking(layoutDirection == .rightToLeft ? 0 : amount)
    }
}

extension View {
    func latinTracking(_ amount: CGFloat) -> some View {
        modifier(LatinTracking(amount: amount))
    }
}

extension ScreenHeader where Subtitle == EmptyView {
    init(title: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(title: title, subtitle: { EmptyView() }, trailing: trailing)
    }
}

extension ScreenHeader where Subtitle == EmptyView, Trailing == EmptyView {
    init(title: String) {
        self.init(title: title, subtitle: { EmptyView() }, trailing: { EmptyView() })
    }
}

/// Apple Settings-style group: an inset rounded container whose rows are separated by hairlines.
/// A flat tint, no rim: inside a glass lens a second rim reads as a box in a box.
struct FormGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                SectionLabel(text: title)
                    .padding(.horizontal, 12)
            }
            VStack(spacing: 0) { content() }
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.inner + 2, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.inner + 2, style: .continuous))
        }
    }
}

/// Inset hairline between rows of a `FormGroup`.
struct FormDivider: View {
    /// Row padding (12) + symbol column (20) + spacing (10): hairlines start at the row title.
    var inset: CGFloat = 42

    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 0.75).padding(.leading, inset)
    }
}

