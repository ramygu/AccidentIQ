import SwiftUI
import AppKit
import ImageIO

// MARK: - Ranking panel
//
// Content of the globe inspector: the three highest countries, then a compact watchlist.
// Chrome stays monochrome; hue appears only in the data (the sparklines).

/// One ranked country, resolved for display.
struct RankingEntry: Identifiable {
    let country: Country
    let rank: Int
    let valueText: String
    let color: Color
    /// Points of the metric's series up to the selected year, normalised to 0...1 on both axes.
    let trend: [CGPoint]
    var id: String { country.iso }
}

extension AppState {
    func rankingEntry(for country: Country) -> RankingEntry {
        RankingEntry(
            country: country,
            rank: rank(of: country.iso) ?? 0,
            valueText: valueText(country),
            color: color(for: country),
            trend: trendPoints(for: country)
        )
    }

    /// The selected metric's history up to the timeline year. Deaths use the deaths series,
    /// rate and change both use the rate series.
    func trendPoints(for country: Country) -> [CGPoint] {
        Self.normalizedTrend(metric == .deaths ? country.deaths : country.rate, through: yearIndex)
    }

    /// Samples `series[0...index]`, skipping gaps. x keeps each year's place on the full
    /// timeline; y is scaled to the samples' own range (a flat series sits at 0.5).
    nonisolated static func normalizedTrend(_ series: [Double?], through index: Int) -> [CGPoint] {
        let lastIndex = min(index, series.count - 1)
        guard lastIndex > 0 else { return [] }
        let span = Double(max(series.count - 1, 1))
        let samples: [(x: Double, y: Double)] = (0...lastIndex).compactMap { i in
            series[i].map { (Double(i) / span, $0) }
        }
        guard samples.count > 1,
              let low = samples.map(\.y).min(),
              let high = samples.map(\.y).max() else { return [] }
        let range = high - low
        return samples.map { sample in
            CGPoint(x: sample.x, y: range > 0 ? (sample.y - low) / range : 0.5)
        }
    }

    func regionName(_ region: String) -> String {
        let key = "region." + region
        let text = tr(key)
        return text == key ? region : text
    }
}

struct RankingPanel: View {
    @EnvironmentObject var app: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let podiumSize = 3

    private var isSearching: Bool {
        !app.search.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func toggleCollapsed() {
        if reduceMotion {
            app.isRankingCollapsed.toggle()
        } else {
            withAnimation(Theme.fluidSpring) {
                app.isRankingCollapsed.toggle()
            }
        }
    }

    var body: some View {
        let list = app.filteredRanking
        let showsPodium = !isSearching && list.count > Self.podiumSize
        let podium = showsPodium ? list.prefix(Self.podiumSize).map { app.rankingEntry(for: $0.country) } : []
        let rows = showsPodium ? Array(list.dropFirst(Self.podiumSize)) : list

        VStack(alignment: .leading, spacing: app.isRankingCollapsed ? 0 : 12) {
                header

                if !app.isRankingCollapsed {
                    LiquidGlassSearchBar(placeholder: tr("globe.search"), text: $app.search)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))

                    if list.isEmpty {
                        emptyState
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                if showsPodium {
                                    RankingPodium(entries: podium, selectedISO: app.selectedISO,
                                                  subtitle: { app.regionName($0.region) }) { app.select($0) }
                                        .padding(.bottom, 12)
                                }
                                // The rest share one flat inset tray, the same surface as the top three.
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(rows.enumerated()), id: \.element.country.iso) { index, item in
                                        let isSelected = app.selectedISO == item.country.iso
                                        // No hairline touches the white selection lens.
                                        let previousSelected = index > 0 && app.selectedISO == rows[index - 1].country.iso
                                        if index > 0 {
                                            ListDivider(inset: RankingRow.textInset)
                                                .padding(.trailing, 10)
                                                .opacity(isSelected || previousSelected ? 0 : 1)
                                        }
                                        RankingRow(
                                            entry: app.rankingEntry(for: item.country),
                                            subtitle: app.regionName(item.country.region),
                                            selected: isSelected
                                        ) {
                                            app.select(item.country.iso)
                                        }
                                    }
                                }
                                .padding(RankingRow.trayInset)
                                .background(
                                    RoundedRectangle(cornerRadius: RankingRow.trayRadius, style: .continuous)
                                        .fill(Color.white.opacity(0.05))
                                )
                            }
                            .padding(.top, 4)
                            .padding(.bottom, 12)
                        }
                        .scrollIndicators(.never)
                        .scrollEdgeFade()
                        .frame(maxHeight: .infinity)
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: app.isRankingCollapsed ? nil : .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(tr("globe.ranking"))
                    .font(.system(size: 16.5, weight: .bold))
                    .latinTracking(-0.2)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if !app.isRankingCollapsed {
                    Text("\(tr(app.metric.titleKey)) · \(String(app.year))")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 6)
            GlassIconButton(
                icon: app.isRankingCollapsed ? "chevron.down" : "chevron.up",
                help: tr(app.isRankingCollapsed ? "globe.ranking.show" : "globe.ranking.hide"),
                size: 26,
                action: toggleCollapsed
            )
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if app.isRankingCollapsed { toggleCollapsed() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
            Text(tr("globe.ranking.empty"))
                .font(Theme.Typeface.callout)
                .foregroundStyle(Theme.inkSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

// MARK: - Top three

/// The three highest countries as flat tiles, with the leader set apart: first place spans
/// the panel, second and third share the row beneath it (in reading order). Each tile shows
/// its rank as a large faint numeral and the country's history as a sparkline in its map
/// colour, so the tiles double as a legend for the top of the scale while the chrome stays
/// monochrome.
struct RankingPodium: View {
    let entries: [RankingEntry]
    let selectedISO: String?
    let subtitle: (Country) -> String
    let onSelect: (String) -> Void

    static let spacing: CGFloat = 8

    var body: some View {
        VStack(spacing: Self.spacing) {
            if let leader = entries.first {
                tile(leader, style: .leader)
            }
            HStack(spacing: Self.spacing) {
                ForEach(entries.dropFirst()) { entry in
                    tile(entry, style: .runnerUp)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tile(_ entry: RankingEntry, style: PodiumTile.Style) -> some View {
        PodiumTile(entry: entry, subtitle: subtitle(entry.country), style: style,
                   selected: selectedISO == entry.id) {
            onSelect(entry.id)
        }
    }
}

private struct PodiumTile: View {
    enum Style {
        case leader, runnerUp

        /// Tiles grow with their text (Arabic lines are taller); this keeps the leader generous.
        var minHeight: CGFloat { self == .leader ? 104 : 0 }
        var flag: CGFloat { self == .leader ? 36 : 28 }
        var value: CGFloat { self == .leader ? 30 : 21 }
        var numeral: CGFloat { self == .leader ? 76 : 50 }
    }

    let entry: RankingEntry
    let subtitle: String
    let style: Style
    let selected: Bool
    let onSelect: () -> Void

    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let radius: CGFloat = Theme.Radius.inner

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)

        Button(action: onSelect) {
            ZStack(alignment: .topTrailing) {
                numeral
                VStack(alignment: .leading, spacing: 0) {
                    if style == .leader { leaderHeading } else { runnerUpHeading }
                    Spacer(minLength: 4)
                    HStack(alignment: .bottom, spacing: 8) {
                        valueText
                        if style == .leader {
                            Spacer(minLength: 4)
                            sparkline.frame(width: 118, height: 34)
                        }
                    }
                    if style == .runnerUp {
                        sparkline
                            .frame(height: 20)
                            .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity)
            .frame(minHeight: style.minHeight)
            .background {
                if selected {
                    shape.fill(Color.white.opacity(0.95))
                        .shadow(color: .black.opacity(0.30), radius: 8, y: 3)
                } else {
                    shape.fill(Color.white.opacity(hover ? 0.10 : 0.055))
                }
            }
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(SidebarTabButtonStyle())
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hover = hovering }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.rank). \(entry.country.localizedName), \(entry.valueText)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var ink: Color { selected ? .black : Theme.ink }
    private var secondaryInk: Color { selected ? Color.black.opacity(0.6) : Theme.inkSecondary }

    /// The rank as a large, faint numeral tucked into the trailing corner.
    private var numeral: some View {
        Text("\(entry.rank)")
            .font(.system(size: style.numeral, weight: .heavy, design: .rounded))
            .foregroundStyle(selected ? Color.black.opacity(0.08) : Color.white.opacity(0.09))
            .fixedSize()
            // Horizontal inset follows the reading direction; only the vertical nudge is fixed.
            .padding(.trailing, style == .leader ? 12 : 9)
            .offset(y: style == .leader ? -7 : -5)
            .accessibilityHidden(true)
    }

    private var leaderHeading: some View {
        HStack(spacing: 10) {
            FlagBadge(flag: entry.country.flag, size: style.flag)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.country.localizedName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                }
            }
        }
        .padding(.trailing, 44)
    }

    private var runnerUpHeading: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlagBadge(flag: entry.country.flag, size: style.flag)
            Text(entry.country.localizedName)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var valueText: some View {
        Text(entry.valueText)
            .font(Theme.Typeface.metric(style.value, weight: .bold))
            .latinTracking(style == .leader ? -0.6 : -0.3)
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .contentTransition(.numericText())
    }

    private var sparkline: some View {
        TrendSparkline(
            points: entry.trend,
            color: entry.color,
            onLight: selected,
            lineWidth: style == .leader ? 2 : 1.6,
            showEndDot: true
        )
    }
}

// MARK: - Row

struct RankingRow: View {
    let entry: RankingEntry
    let subtitle: String
    let selected: Bool
    let onSelect: () -> Void

    /// The tray the rows sit in, and the gap between its edge and a row's lens.
    static let trayRadius: CGFloat = 18
    static let trayInset: CGFloat = 4
    static let padding: CGFloat = 8
    static let rankWidth: CGFloat = 24
    static let flag: CGFloat = 30
    /// Hairlines start at the country name (padding + rank + spacing + flag + spacing).
    static let textInset: CGFloat = padding + rankWidth + 9 + flag + 10

    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Concentric with the tray: its radius minus the inset.
        let shape = RoundedRectangle(cornerRadius: Self.trayRadius - Self.trayInset, style: .continuous)
        let ink: Color = selected ? .black : Theme.ink
        let secondaryInk: Color = selected ? Color.black.opacity(0.55) : Theme.inkTertiary

        Button(action: onSelect) {
            HStack(spacing: 9) {
                // Rounded numerals, like the large ones on the top three.
                Text("\(entry.rank)")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(selected ? Color.black.opacity(0.35) : Color.white.opacity(0.3))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: Self.rankWidth)

                FlagBadge(flag: entry.country.flag, size: Self.flag)
                    .padding(.trailing, 1)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(entry.country.localizedName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                }

                Spacer(minLength: 4)

                TrendSparkline(
                    points: entry.trend,
                    color: entry.color,
                    onLight: selected,
                    lineWidth: 1.6,
                    showEndDot: true
                )
                .frame(width: 40, height: 17)

                Text(entry.valueText)
                    .font(Theme.Typeface.metric(14, weight: .bold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 38, alignment: .trailing)
            }
            .padding(.horizontal, Self.padding)
            .padding(.vertical, 8)
            .background {
                if selected {
                    // Selection is the solid white lens used across the app.
                    shape.fill(Color.white.opacity(0.95))
                        .shadow(color: .black.opacity(0.30), radius: 8, y: 3)
                } else if hover {
                    shape.fill(Color.white.opacity(0.07))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(SidebarTabButtonStyle())
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hover = hovering }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.rank). \(entry.country.localizedName), \(entry.valueText)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Shared pieces

/// A country's official flag loaded from the bundled flag pack (`Resources/flags/{iso2}.png`),
/// presented as a crisp rounded badge with a subtle glass sheen and hairline rim.
struct FlagBadge: View {
    let flag: String
    /// Width in points; the badge is 10:7.
    var size: CGFloat = 28
    /// Draws a white selection ring around the badge.
    var ringed = false

    var body: some View {
        let height = (size * 0.7).rounded()
        let radius = max(3, (size * 0.20).rounded())
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let rimWidth: CGFloat = size >= 24 ? 0.75 : 0.5

        Group {
            if let art = FlagArt.art(for: flag) {
                ZStack {
                    switch art.layout {
                    case .fitFramed:
                        shape.fill(Color.white.opacity(0.08))
                        Image(decorative: art.image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .padding(max(2, size * 0.10))
                    case .fillCropped:
                        Image(decorative: art.image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: size, height: height)
                    case .fillBadge:
                        Image(decorative: art.image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: size, height: height)
                    }
                }
                .frame(width: size, height: height)
                .overlay {
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.14),
                            Color.clear,
                            Color.black.opacity(0.08)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.30), Color.white.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: rimWidth
                    )
                    .allowsHitTesting(false)
                }
            } else {
                Text(flag).font(.system(size: height))
            }
        }
        .frame(width: size, height: height)
        .shadow(color: .black.opacity(0.28), radius: 2.5, y: 1)
        .padding(ringed ? 3 : 0)
        .overlay {
            if ringed {
                RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                    .strokeBorder(Color.white, lineWidth: 1.5)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Loads official country flag PNGs from the bundled `Resources/flags/` directory and caches them.
@MainActor
enum FlagArt {
    enum Layout {
        /// Standard rectangular national flags: shown unclipped across the 10:7 badge.
        case fillBadge
        /// Square national flags (Switzerland): aspect-filled so the cross stays geometrically square.
        case fillCropped
        /// Non-rectangular pennants (Nepal): centered whole inside a matching frosted badge.
        case fitFramed
    }

    struct Art {
        let image: CGImage
        let layout: Layout
    }

    private static var cache: [String: Art] = [:]

    private static let searchDirectories: [URL] = {
        var dirs: [URL] = []
        if let res = Bundle.main.resourceURL {
            dirs.append(res.appendingPathComponent("flags", isDirectory: true))
        }
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // RoadRiskAtlas
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // RoadRiskAtlas package root
        dirs.append(sourceRoot.appendingPathComponent("Resources/flags", isDirectory: true))
        return dirs
    }()

    static func art(for flag: String) -> Art? {
        if let cached = cache[flag] { return cached }
        guard let code = iso2(from: flag), let art = loadBundledFlag(iso2: code) else { return nil }
        cache[flag] = art
        return art
    }

    /// Decodes a regional-indicator flag emoji (e.g. "🇸🇦") or raw 2-letter ISO code into lowercase ISO-2 ("sa").
    static func iso2(from flag: String) -> String? {
        let trimmed = flag.trimmingCharacters(in: .whitespacesAndNewlines)
        let scalars = trimmed.unicodeScalars
        if scalars.count == 2 {
            let base: UInt32 = 127397
            var decoded = ""
            var allRegional = true
            for s in scalars {
                if s.value >= base + 65, s.value <= base + 90, let ascii = UnicodeScalar(s.value - base) {
                    decoded.append(Character(ascii))
                } else {
                    allRegional = false
                    break
                }
            }
            if allRegional { return decoded.lowercased() }
            if trimmed.allSatisfy({ $0.isASCII && $0.isLetter }) {
                return trimmed.lowercased()
            }
        }
        return nil
    }

    private static func loadBundledFlag(iso2: String) -> Art? {
        let filename = "\(iso2).png"
        let fm = FileManager.default
        guard let url = searchDirectories
            .map({ $0.appendingPathComponent(filename) })
            .first(where: { fm.fileExists(atPath: $0.path) }),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let aspect = Double(image.width) / Double(max(image.height, 1))
        let layout: Layout
        if aspect < 0.90 {
            layout = .fitFramed
        } else if aspect < 1.15 {
            layout = .fillCropped
        } else {
            layout = .fillBadge
        }
        return Art(image: image, layout: layout)
    }
}

/// A Stocks-style sparkline. Time always runs left to right, as in the charts.
struct TrendSparkline: View {
    let points: [CGPoint]
    let color: Color
    /// Draws in black for use on the white selection lens.
    var onLight = false
    var lineWidth: CGFloat = 1.6
    var showEndDot = false

    var body: some View {
        let stroke: Color = onLight ? Color.black.opacity(0.78) : color
        let padX: CGFloat = showEndDot ? 2.5 : 1
        let padY: CGFloat = showEndDot ? 3 : 2

        ZStack {
            SparklineShape(points: points, closed: true, insetX: padX, insetY: padY)
                .fill(
                    LinearGradient(
                        colors: [stroke.opacity(onLight ? 0.14 : 0.30), stroke.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            SparklineShape(points: points, closed: false, insetX: padX, insetY: padY)
                .stroke(stroke, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            if showEndDot, let last = points.last, points.count > 1 {
                GeometryReader { geo in
                    let inset = CGRect(origin: .zero, size: geo.size).insetBy(dx: padX, dy: padY)
                    let pos = CGPoint(x: inset.minX + last.x * inset.width, y: inset.maxY - last.y * inset.height)
                    Circle()
                        .fill(stroke)
                        .frame(width: 4, height: 4)
                        .shadow(color: stroke.opacity(onLight ? 0.15 : 0.65), radius: 2.5)
                        .position(pos)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

private struct SparklineShape: Shape {
    let points: [CGPoint]
    let closed: Bool
    var insetX: CGFloat = 1
    var insetY: CGFloat = 2

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first, points.count > 1 else { return path }
        // Keep headroom so the stroke's round caps and optional endpoint dot are not clipped.
        let inset = rect.insetBy(dx: insetX, dy: insetY)
        func position(_ p: CGPoint) -> CGPoint {
            CGPoint(x: inset.minX + p.x * inset.width, y: inset.maxY - p.y * inset.height)
        }
        path.move(to: position(first))
        for point in points.dropFirst() {
            path.addLine(to: position(point))
        }
        if closed, let last = points.last {
            path.addLine(to: CGPoint(x: position(last).x, y: rect.maxY))
            path.addLine(to: CGPoint(x: position(first).x, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

extension View {
    /// Fades scrolling content into the glass at the top and bottom edges.
    func scrollEdgeFade(top: CGFloat = 8, bottom: CGFloat = 16) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: top)
                Rectangle().fill(.black)
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: bottom)
            }
        }
    }
}
