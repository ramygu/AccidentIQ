import SwiftUI
import Charts
import AppKit

struct GlobeHost: NSViewRepresentable {
    let controller: GlobeController
    func makeNSView(context: Context) -> GlobeSCNView { controller.view }
    func updateNSView(_ nsView: GlobeSCNView, context: Context) {}
}

extension AppState {
    func valueText(_ c: Country, metric m: Metric? = nil) -> String {
        guard let v = value(c, metric: m) else { return "—" }
        switch m ?? metric {
        case .rate: return Fmt.number(v, digits: 1)
        case .deaths: return Fmt.number(v)
        case .change: return Fmt.signedPercent(v)
        }
    }

    func color(for c: Country) -> Color {
        guard let v = value(c) else { return .gray }
        return scale.rgb(v).color
    }
}

// MARK: - Layout
//
// The globe fills the window. On the leading side, one panel with the world totals and the
// map indicator; on the trailing side, a full-height inspector that shows the ranking, or a
// country's details once one is picked. Map controls sit in grouped glass capsules at the top
// of the globe area, and the timeline floats centred under the globe.

struct GlobeScreen: View {
    @EnvironmentObject var app: AppState

    static let inspectorWidth: CGFloat = 340
    static let worldPanelWidth: CGFloat = 300
    private static let timelineWidth: CGFloat = 640

    var body: some View {
        ZStack {
            if app.globe == nil {
                ProgressView().controlSize(.large)
            }

            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    ControlPanel()
                        .frame(width: Self.worldPanelWidth)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    MapControls()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

                    TimeBar()
                        .frame(maxWidth: Self.timelineWidth)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }

                GlobeInspector()
                    .frame(width: Self.inspectorWidth)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .padding(.top, 38)
            .padding(.bottom, 16)
            .animation(Theme.fluidSpring, value: app.isControlPanelCollapsed)
            .animation(Theme.fluidSpring, value: app.mapMode)
        }
    }
}

// MARK: - Inspector

/// One full-height glass inspector: the ranking by default, a country's details when one is
/// selected (with a back button to the ranking). Collapsing the ranking leaves its header.
struct GlobeInspector: View {
    @EnvironmentObject var app: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if app.selectedCountry != nil {
                CountryCard()
                    .transition(.opacity.combined(with: .offset(y: 8)))
            } else {
                RankingPanel()
                    .transition(.opacity)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .nativeLiquidGlass(variant: .regular, in: RoundedRectangle(cornerRadius: Theme.Radius.card + 2, style: .continuous))
        .animation(reduceMotion ? nil : Theme.fluidSpring, value: app.selectedISO == nil)
        .animation(reduceMotion ? nil : Theme.fluidSpring, value: app.isRankingCollapsed)
    }
}

// MARK: - Map controls

/// Grouped glass capsules, as in Apple Maps: view mode, zoom, layers, then camera.
struct MapControls: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(spacing: 10) {
            MapModeControl()

            GlassControlGroup {
                ControlGroupButton(icon: "plus", help: tr("globe.zoomIn")) { app.globe?.zoomIn() }
                ControlGroupDivider()
                ControlGroupButton(icon: "minus", help: tr("globe.zoomOut")) { app.globe?.zoomOut() }
            }

            if app.mapMode == .threeD {
                GlassControlGroup {
                    ControlGroupButton(icon: "chart.bar.fill", help: tr("globe.bars"), isOn: app.showBars) {
                        app.showBars.toggle()
                    }
                    ControlGroupDivider()
                    ControlGroupButton(icon: "arrow.trianglehead.2.clockwise.rotate.90",
                                       help: tr("globe.autorotate"), isOn: app.autoRotate) {
                        app.autoRotate.toggle()
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
            }

            GlassControlGroup {
                ControlGroupButton(icon: "scope", help: tr("globe.reset")) {
                    app.select(nil)
                    app.globe?.resetCamera()
                }
                if let selected = app.selectedCountry {
                    ControlGroupDivider()
                    ControlGroupButton(icon: "location.fill", help: selected.localizedName) {
                        app.globe?.focus(lat: selected.lat, lon: selected.lon,
                                         distance: app.mapMode == .twoD ? 1.55 : 2.35)
                    }
                }
            }
        }
    }
}

/// A vertical glass capsule holding a few related map buttons.
struct GlassControlGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .padding(3)
            .nativeLiquidGlass(variant: .regular, in: Capsule())
    }
}

/// Hairline between buttons of a `GlassControlGroup`.
struct ControlGroupDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(width: 18, height: 0.75)
            .padding(.vertical, 1)
            .accessibilityHidden(true)
    }
}

/// A round button inside a `GlassControlGroup`. Toggles show the app's white selection lens.
struct ControlGroupButton: View {
    let icon: String
    let help: String
    var isOn: Bool? = nil
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let size: CGFloat = 34

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn == true ? Color.black : Color.white.opacity(hovering ? 1 : 0.86))
                .frame(width: Self.size, height: Self.size)
                .background {
                    if isOn == true {
                        Circle().fill(Color.white.opacity(0.94))
                    } else if hovering {
                        Circle().fill(Color.white.opacity(0.09))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(SidebarTabButtonStyle())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isOn)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn == true ? .isSelected : [])
    }
}

/// 3D / 2D as a vertical capsule; the active mode is the app's solid white lens.
struct MapModeControl: View {
    @EnvironmentObject var app: AppState
    @State private var hoveredMode: MapMode?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct ModeItem: Identifiable {
        let mode: MapMode
        let label: String
        let icon: String
        let helpKey: String
        var id: MapMode { mode }
    }

    private let items: [ModeItem] = [
        .init(mode: .threeD, label: "3D", icon: "globe.europe.africa.fill", helpKey: "globe.mode.3d"),
        .init(mode: .twoD, label: "2D", icon: "map.fill", helpKey: "globe.mode.2d"),
    ]

    private var selectedIndex: Int {
        items.firstIndex(where: { $0.mode == app.mapMode }) ?? 0
    }

    var body: some View {
        VStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = app.mapMode == item.mode
                let isHovered = hoveredMode == item.mode
                Button {
                    guard app.mapMode != item.mode else { return }
                    app.mapMode = item.mode
                } label: {
                    VStack(spacing: 1.5) {
                        Image(systemName: item.icon)
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 11, weight: .semibold))
                        Text(item.label)
                            .font(.system(size: 10, weight: .bold))
                            .latinTracking(0.2)
                    }
                    .foregroundStyle(isSelected ? Color.black : Color.white.opacity(isHovered ? 0.95 : 0.66))
                    .frame(width: ControlGroupButton.size, height: 38)
                    .background(
                        Capsule().fill(Color.white.opacity((isHovered && !isSelected) ? 0.08 : 0.0))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(tr(item.helpKey))
                .accessibilityLabel(tr(item.helpKey))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .onHover { hovering in
                    hoveredMode = hovering ? item.mode : (hoveredMode == item.mode ? nil : hoveredMode)
                }
            }
        }
        .background {
            GeometryReader { geo in
                let count = max(items.count, 1)
                let spacing: CGFloat = 2
                let itemH = max(0, (geo.size.height - spacing * CGFloat(count - 1)) / CGFloat(count))
                Capsule()
                    .fill(Color.white.opacity(0.94))
                    .frame(width: geo.size.width, height: itemH)
                    .offset(y: CGFloat(selectedIndex) * (itemH + spacing))
                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selectedIndex)
            }
            .allowsHitTesting(false)
        }
        .padding(3)
        .nativeLiquidGlass(variant: .regular, in: Capsule())
    }
}

struct HoverTooltipOverlay: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var hoverState: HoverState
    @State private var tooltipSize: CGSize = .zero

    var body: some View {
        if let h = hoverState.hovered, let c = app.countryByISO[h.iso] {
            GeometryReader { geometry in
                HoverTooltip(country: c)
                    .environment(\.layoutDirection, app.lang == .ar ? .rightToLeft : .leftToRight)
                    .frame(maxWidth: 250, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        GeometryReader { tooltip in
                            Color.clear.preference(key: TooltipSizeKey.self, value: tooltip.size)
                        }
                    }
                    .offset(
                        x: max(12, min(h.point.x + 16, geometry.size.width - tooltipSize.width - 12)),
                        y: max(12, min(h.point.y + 16, geometry.size.height - tooltipSize.height - 12))
                    )
            }
            .environment(\.layoutDirection, .leftToRight)
            .onPreferenceChange(TooltipSizeKey.self) { tooltipSize = $0 }
            .allowsHitTesting(false)
        }
    }
}

private struct TooltipSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

// MARK: - Hover tooltip

struct HoverTooltip: View {
    @EnvironmentObject var app: AppState
    let country: Country

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 9) {
            FlagBadge(flag: country.flag, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(country.localizedName).font(.system(size: 13, weight: .semibold))
                HStack(spacing: 4) {
                    Circle().fill(app.color(for: country)).frame(width: 7, height: 7)
                    Text("\(app.valueText(country)) \(tr(app.metric.unitKey))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .nativeLiquidGlass(variant: .regular, interactive: false, in: shape)
        .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
    }
}

// MARK: - Left control panel

struct ControlPanel: View {
    @EnvironmentObject var app: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func toggleCollapsed() {
        if reduceMotion {
            app.isControlPanelCollapsed.toggle()
        } else {
            withAnimation(Theme.fluidSpring) {
                app.isControlPanelCollapsed.toggle()
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: app.isControlPanelCollapsed ? 0 : 16) {
            header

            if !app.isControlPanelCollapsed {
                worldTotals
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                Hairline()
                    .transition(.opacity)
                indicatorSection
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .padding(18)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .nativeLiquidGlass(variant: .regular, in: RoundedRectangle(cornerRadius: Theme.Radius.card + 2, style: .continuous))
        .animation(Theme.fluidSpring, value: app.isControlPanelCollapsed)
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("globe.title"))
                    .font(.system(size: 19, weight: .bold))
                    .latinTracking(-0.3)
                if !app.isControlPanelCollapsed {
                    Text(tr("globe.subtitle"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            GlassIconButton(
                icon: app.isControlPanelCollapsed ? "chevron.down" : "chevron.up",
                help: tr(app.isControlPanelCollapsed ? "globe.controls.show" : "globe.controls.hide"),
                size: 26,
                action: toggleCollapsed
            )
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if app.isControlPanelCollapsed { toggleCollapsed() }
        }
    }

    /// The world's two figures for the timeline year, sitting directly on the Liquid Glass
    /// without inner boxes — only the numbers and their trend charts.
    private var worldTotals: some View {
        HStack(alignment: .top, spacing: 14) {
            kpi(title: tr("globe.kpi.deaths"), value: Fmt.compact(app.worldDeaths), trend: app.worldDeathsTrend)
            VerticalHairline()
                .padding(.vertical, 4)
            kpi(title: tr("globe.kpi.rate"), value: app.globalRate.map { Fmt.number($0, digits: 1) } ?? "—",
                trend: app.worldRateTrend)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var indicatorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: tr("globe.metric"))
            LiquidGlassSegmentedPicker(
                selection: $app.metric,
                options: Metric.allCases.map {
                    LiquidGlassSegmentedPicker.Option(value: $0, title: tr($0.titleKey + ".short"))
                }
            )
            Text(tr(app.metric.titleKey))
                .font(Theme.Typeface.callout)
                .foregroundStyle(Theme.inkSecondary)
                .padding(.top, 2)
            LegendBar(scale: app.scale, marker: app.worldMarker, markerText: app.worldMarkerText)
        }
    }

    private func kpi(title: String, value: String, trend: [CGPoint]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(value)
                .font(Theme.Typeface.metric(26, weight: .bold))
                .latinTracking(-0.6)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText())
            // The world is white in every chart (the dashed world line), so its trend is too.
            TrendSparkline(points: trend, color: Color.white.opacity(0.88), lineWidth: 1.8, showEndDot: true)
                .frame(height: 24)
                .padding(.top, 5)
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.snappy(duration: 0.25), value: value)
    }
}

extension AppState {
    /// The world rate from 2000 to the timeline year, normalised for a sparkline.
    var worldRateTrend: [CGPoint] {
        guard let global = world?.aggregates["GLOBAL"] else { return [] }
        return Self.normalizedTrend(global, through: yearIndex)
    }

    /// Estimated world deaths (sum of the countries) from 2000 to the timeline year.
    var worldDeathsTrend: [CGPoint] {
        guard let world else { return [] }
        let totals: [Double?] = world.years.indices.map { i in
            let values = world.countries.compactMap { $0.deaths.indices.contains(i) ? $0.deaths[i] : nil }
            return values.isEmpty ? nil : values.reduce(0, +)
        }
        return Self.normalizedTrend(totals, through: yearIndex)
    }

    /// The world figure for the active metric, marked on the map legend.
    /// Deaths have no comparable world value per country, so they get no marker.
    var worldMarker: Double? {
        switch metric {
        case .rate:
            return globalRate
        case .change:
            guard let global = world?.aggregates["GLOBAL"],
                  let first = global.first ?? nil, first > 0,
                  global.indices.contains(yearIndex), let now = global[yearIndex] else { return nil }
            return (now - first) / first * 100
        case .deaths:
            return nil
        }
    }

    var worldMarkerText: String? {
        guard let value = worldMarker else { return nil }
        let formatted = metric == .change ? Fmt.signedPercent(value) : Fmt.number(value, digits: 1)
        return "\(tr("country.world")) \(formatted)"
    }
}
