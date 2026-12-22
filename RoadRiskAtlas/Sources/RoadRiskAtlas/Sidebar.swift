import SwiftUI

// MARK: - Floating Liquid Glass sidebar
//
// One full-height glass lens. Destinations are grouped under quiet headings and drawn as
// plain SF Symbols with their titles, as in macOS sidebars; the active row is the solid white
// lens used across the app and glides between rows. Engine status is a small dot on the
// About the Model row only while the engine is starting or has failed.

struct Sidebar: View {
    @EnvironmentObject var app: AppState
    @Binding var isCompact: Bool
    @Namespace private var selectionSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let expandedWidth: CGFloat = 220
    static let compactWidth: CGFloat = 64
    static let rowHeight: CGFloat = 36
    static let rowSpacing: CGFloat = 2
    private static let cornerRadius: CGFloat = 26
    private static let appIcon = AppDelegate.loadAppIcon()

    /// Where the data is explored, then where it is analysed.
    private static let groups: [(key: String, tabs: [AppTab])] = [
        ("sidebar.group.explore", [.globe, .compare]),
        ("sidebar.group.analyze", [.predict, .video, .insights, .model]),
    ]

    private var engineStatus: SidebarItem.Status? {
        switch app.engine.state {
        case .ready, .idle: return nil
        case .starting(let text): return .busy(text)
        case .failed: return .failed
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.bottom, 22)

            navigation

            Spacer(minLength: 12)

            languageControl
        }
        .padding(.horizontal, isCompact ? 9 : 10)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: isCompact ? Self.compactWidth : Self.expandedWidth)
        .frame(maxHeight: .infinity)
        .nativeLiquidGlass(variant: .regular, in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .animation(reduceMotion ? nil : Theme.fluidSpring, value: isCompact)
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        if isCompact {
            VStack(spacing: 12) {
                appIconView(size: 32)
                collapseButton
            }
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 10) {
                appIconView(size: 32)
                HStack(spacing: 0) {
                    Text("Accident")
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(Theme.ink)
                    Text("IQ")
                        .font(.system(size: 16.5, weight: .light))
                        .foregroundStyle(Theme.inkSecondary)
                }
                .latinTracking(-0.3)
                .lineLimit(1)
                Spacer(minLength: 4)
                collapseButton
            }
            // The wordmark is Latin; keep it reading left to right in both languages.
            .environment(\.layoutDirection, .leftToRight)
            .padding(.leading, 4)
        }
    }

    @ViewBuilder
    private func appIconView(size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        Group {
            if let image = Self.appIcon {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: "globe.europe.africa.fill")
                    .font(.system(size: size * 0.56, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.5), radius: 5, y: 2)
        .accessibilityHidden(true)
    }

    private var collapseButton: some View {
        GlassIconButton(
            icon: "sidebar.left",
            help: tr(isCompact ? "sidebar.expand" : "sidebar.collapse"),
            size: 28
        ) {
            isCompact.toggle()
        }
    }

    // MARK: Navigation

    private var navigation: some View {
        VStack(alignment: .leading, spacing: isCompact ? 10 : 16) {
            ForEach(Array(Self.groups.enumerated()), id: \.offset) { index, group in
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    if isCompact {
                        if index > 0 {
                            Capsule()
                                .fill(Theme.hairline)
                                .frame(width: 22, height: 1)
                                .frame(maxWidth: .infinity)
                                .padding(.bottom, 8)
                        }
                    } else {
                        Text(tr(group.key))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.inkTertiary)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(group.tabs) { tab in
                        SidebarItem(
                            tab: tab,
                            shortcut: (AppTab.allCases.firstIndex(of: tab) ?? 0) + 1,
                            selected: app.tab == tab,
                            isCompact: isCompact,
                            selectionSpace: selectionSpace,
                            status: tab == .model ? engineStatus : nil
                        ) {
                            guard app.tab != tab else { return }
                            app.tab = tab
                        }
                    }
                }
            }
        }
        // The selection lens glides between rows instead of each row redrawing its own.
        .animation(reduceMotion ? nil : Theme.fluidSpring, value: app.tab)
    }

    // MARK: Footer

    @ViewBuilder
    private var languageControl: some View {
        if isCompact {
            CompactLanguageButton()
        } else {
            LiquidGlassSegmentedPicker(
                selection: $app.lang,
                options: AppLanguage.allCases.map { .init(value: $0, title: $0.title) }
            )
            .environment(\.layoutDirection, .leftToRight)
        }
    }
}

/// Compact sidebar footer: one tap switches language (and with it the layout direction).
private struct CompactLanguageButton: View {
    @EnvironmentObject var app: AppState
    @State private var hover = false

    var body: some View {
        Button {
            // Switching language reverses the whole layout; keep that relayout out of
            // any surrounding animation transaction.
            app.lang = app.lang == .ar ? .en : .ar
        } label: {
            Text(app.lang == .ar ? "EN" : "ع")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 34)
                .nativeLiquidGlass(
                    variant: .clear,
                    tint: .white.opacity(hover ? 0.08 : 0.02),
                    interactive: true,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(tr("lang.switch"))
        .accessibilityLabel(tr("lang.switch"))
    }
}

// MARK: - Row

struct SidebarTabButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : Theme.quickSpring, value: configuration.isPressed)
    }
}

struct SidebarItem: View {
    enum Status {
        case busy(String)
        case failed
    }

    let tab: AppTab
    /// The ⌘-number shortcut bound to this tab in the View menu.
    let shortcut: Int
    let selected: Bool
    let isCompact: Bool
    let selectionSpace: Namespace.ID
    var status: Status? = nil
    let action: () -> Void

    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String { tr("tab." + tab.rawValue) }

    private var statusText: String? {
        switch status {
        case .busy(let text): return "\(tr("engine.title")): \(text)"
        case .failed: return "\(tr("engine.title")): \(tr("engine.failed"))"
        case nil: return nil
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)

        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? Color.black : Theme.ink.opacity(hover ? 0.95 : 0.72))
                    .frame(width: 22)
                    .overlay(alignment: .topTrailing) {
                        statusDot.offset(x: 5, y: -4)
                    }
                if !isCompact {
                    Text(title)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.black : Theme.ink.opacity(hover ? 1 : 0.84))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, isCompact ? 0 : 10)
            .frame(maxWidth: .infinity, alignment: isCompact ? .center : .leading)
            .frame(height: Sidebar.rowHeight)
            .background {
                if selected {
                    shape.fill(Color.white.opacity(0.94))
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                        .matchedGeometryEffect(id: "sidebar.selection", in: selectionSpace)
                } else if hover {
                    shape.fill(Color.white.opacity(0.07))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(SidebarTabButtonStyle())
        // The ⌘-number shortcut lives in the View menu and the tooltip, not in the row.
        .help(statusText.map { "\(title) · \($0)" } ?? "\(title)  ⌘\(shortcut)")
        .accessibilityLabel(statusText.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                hover = hovering
            }
        }
    }

    @ViewBuilder
    private var statusDot: some View {
        switch status {
        case .failed:
            Circle()
                .fill(Theme.red)
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.65), lineWidth: 1.5))
        case .busy:
            Circle()
                .fill(selected ? Color.black : Color.white)
                .frame(width: 7, height: 7)
                .phaseAnimator([0.35, 1.0]) { dot, phase in
                    dot.opacity(reduceMotion ? 1 : phase)
                } animation: { _ in
                    .easeInOut(duration: 0.8)
                }
        case nil:
            EmptyView()
        }
    }
}
