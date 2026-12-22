import SwiftUI
import Charts
import AppKit

// MARK: - Engine status (shared by Predict and Model screens)

struct EngineStatusCard: View {
    var body: some View {
        GlassCard(padding: 22, radius: Theme.Radius.card, variant: .clear) {
            EngineStatusBody()
        }
    }
}

/// The engine's state with its recovery actions, without a lens of its own.
struct EngineStatusBody: View {
    @EnvironmentObject var app: AppState

    var body: some View {
            VStack(spacing: 14) {
                switch app.engine.state {
                case .starting(let text):
                    ProgressView().controlSize(.large)
                    Text(text).font(.system(size: 15, weight: .semibold))
                    Text(tr("engine.firstStart"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                case .failed(let message):
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                    Text(tr("engine.failedTitle"))
                        .font(.system(size: 16, weight: .bold))
                    Text(message)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.82))
                        .textSelection(.enabled)
                        .lineLimit(12)
                        .frame(maxWidth: 560)
                        .multilineTextAlignment(.leading)
                    EngineButtons()
                case .idle:
                    Image(systemName: "power")
                        .font(.system(size: 28))
                        .foregroundStyle(Theme.textSecondary)
                    Text(tr("engine.idleBody"))
                        .font(.system(size: 13))
                    EngineButtons()
                case .ready:
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.white)
                    Text(tr("engine.ready"))
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 190)
    }
}

struct EngineButtons: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 10) {
            Button {
                Task { await app.engine.restart() }
            } label: {
                Label(tr("engine.retry"), systemImage: "arrow.clockwise")
            }
            .nativeGlassButton(prominent: true)

            Button {
                choosePython()
            } label: {
                Label(tr("engine.choosePython"), systemImage: "folder")
            }
            .nativeGlassButton()
        }
    }

    func choosePython() {
        let panel = NSOpenPanel()
        panel.message = tr("engine.choosePython.msg")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        let fm = FileManager.default
        let appSupport = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/AccidentIQ", isDirectory: true)
        if fm.fileExists(atPath: appSupport.path) {
            panel.directoryURL = appSupport
        } else if let root = MLEngine.mlRoot() {
            panel.directoryURL = root
        } else {
            panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        }
        if panel.runModal() == .OK, let url = panel.url {
            let candidates = MLEngine.expandPythonCandidate(url.path)
            if let resolved = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) ?? candidates.first {
                UserDefaults.standard.set(resolved, forKey: "pythonPath")
                Task { await app.engine.restart() }
            }
        }
    }
}

// MARK: - About the Model
//
// Written for someone opening the app for the first time: what the model estimates, how it
// learned, how accurate it is, what it leans on, and where the data comes from. Figures are
// read from the served bundle's /meta; nothing here needs a statistics background.

struct ModelScreen: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                    ScreenHeader(title: tr("model.title")) {
                        Text(tr("about.subtitle"))
                            .font(Theme.Typeface.body)
                            .foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1)
                    } trailing: {
                        EmptyView()
                    }
                    whatItEstimates
                    if let meta = app.engine.meta {
                        howItLearned(meta)
                        if let m = meta.metrics { accuracy(m) }
                        ModelImportanceSection(meta: meta)
                    } else {
                        engineStandaloneCard
                    }
                    sources
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 26)
                .padding(.top, 38)
                .padding(.bottom, 34)
            }
            .scrollIndicators(.never)
        }
    }

    /// 513,431 → "513,000": round people counts so they read as plain numbers.
    static func people(_ count: Int) -> String {
        Fmt.number(Double((count + 500) / 1000 * 1000))
    }

    // MARK: - What it estimates

    var whatItEstimates: some View {
        GlassSection(title: tr("about.what.title")) {
            VStack(alignment: .leading, spacing: 16) {
                Text(tr("about.what.body"))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                SeverityScale()
                Text(tr("about.what.example"))
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - How it learned

    func howItLearned(_ meta: MLMeta) -> some View {
        let rows = meta.dataset?.rows ?? [:]
        let year = String(meta.metrics?.year ?? 2024)
        let steps: [(title: String, detail: String)] = [
            (tr("about.how.learn"), String(format: tr("about.how.learn.detail"), Self.people(rows["train"] ?? 0))),
            (tr("about.how.blend"), tr("about.how.blend.detail")),
            (tr("about.how.test"), String(format: tr("about.how.test.detail"), Self.people(rows["test"] ?? 0), year)),
        ]
        return GlassSection(title: tr("about.how.title")) {
            PipelineSteps(steps: steps)
        }
    }

    // MARK: - Accuracy

    /// Three plain figures, each beside what guessing would score on the same 2024 people.
    func accuracy(_ m: MLMetrics) -> some View {
        let coinFlip = String(format: tr("about.acc.coin"), Fmt.percent(0.5, digits: 0))
        let year = String(m.year ?? 2024)
        return VStack(alignment: .leading, spacing: Theme.Spacing.header) {
            SectionHeader(title: tr("about.acc.title"), subtitle: String(format: tr("about.acc.subtitle"), year))
            MetricRow {
                GlassKPITile(
                    title: tr("about.acc.injured"),
                    value: Fmt.percent(m.triage.accuracyDecided, digits: 0),
                    subtitle: String(format: tr("about.acc.injured.detail"), Fmt.percent(m.triage.coverage, digits: 0)),
                    icon: "bandage.fill",
                    visual: .baseline(value: m.triage.accuracyDecided, reference: m.triage.majorityBaselineDecided,
                                      label: String(format: tr("about.acc.usual"),
                                                    Fmt.percent(m.triage.majorityBaselineDecided, digits: 0))))
                GlassKPITile(
                    title: tr("about.acc.severe"),
                    value: Fmt.percent(m.severe.rocAuc, digits: 0),
                    subtitle: tr("about.acc.pairs"),
                    icon: "exclamationmark.triangle.fill",
                    visual: .baseline(value: m.severe.rocAuc, reference: 0.5, label: coinFlip))
                if let fatal = m.fatal {
                    GlassKPITile(
                        title: tr("about.acc.fatal"),
                        value: Fmt.percent(fatal.rocAuc, digits: 0),
                        subtitle: tr("about.acc.pairs"),
                        icon: "heart.slash.fill",
                        visual: .baseline(value: fatal.rocAuc, reference: 0.5, label: coinFlip))
                }
            }
        }
    }

    // MARK: - Engine (only when the model has not loaded)

    var engineStandaloneCard: some View {
        GlassSection(title: tr("engine.title")) {
            PredictPill(text: stateText, dot: stateBadgeColor)
        } content: {
            EngineStatusBody()
        }
    }

    var stateBadgeColor: Color {
        switch app.engine.state {
        case .ready: return Theme.green
        case .starting: return Theme.amber
        case .failed: return Theme.red
        case .idle: return .gray
        }
    }

    var stateText: String {
        switch app.engine.state {
        case .ready: return tr("engine.ready")
        case .starting(let s): return s
        case .failed: return tr("engine.failedTitle")
        case .idle: return tr("engine.idle")
        }
    }

    // MARK: - Sources

    var sources: some View {
        let crss = app.crashStats.map {
            String(format: tr("about.src.crss.detail"), $0.span, Self.people($0.samplePersons))
        } ?? tr("about.src.crss.short")
        return GlassSection(title: tr("about.src.title"), padding: 16) {
            Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 0) {
                GridRow {
                    ListRow(icon: "car.2.fill", title: tr("about.src.crss"), detail: crss)
                    ListRow(icon: "globe.europe.africa.fill", title: tr("about.src.who"), detail: tr("about.src.who.detail"))
                }
                GridRow {
                    ListDivider()
                    ListDivider()
                }
                GridRow {
                    ListRow(icon: "person.3.fill", title: tr("about.src.pop"), detail: tr("about.src.pop.detail"))
                    ListRow(icon: "map.fill", title: tr("about.src.borders"), detail: tr("about.src.borders.detail"))
                }
            }
        }
    }
}

// MARK: - Pieces

/// The four injury levels the model gives a chance for, mildest first, in their result colours.
private struct SeverityScale: View {
    static let levels = ["Uninjured", "Minor", "Serious", "Fatal"]

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(Self.levels, id: \.self) { cls in
                VStack(alignment: .leading, spacing: 8) {
                    Capsule()
                        .fill(Theme.severity(cls))
                        .frame(height: 4)
                    Text(ResultCard.shortClassName(cls))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .padding(.leading, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Numbered stages joined by a hairline, read in the layout direction.
private struct PipelineSteps: View {
    let steps: [(title: String, detail: String)]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 0) {
                        Text("\(index + 1)")
                            .font(Theme.Typeface.metric(12, weight: .bold))
                            .foregroundStyle(index == steps.count - 1 ? Color.black : Theme.ink)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(index == steps.count - 1 ? Color.white.opacity(0.92) : Color.white.opacity(0.1)))
                        if index < steps.count - 1 {
                            Rectangle()
                                .fill(Theme.hairline)
                                .frame(height: 1)
                                .padding(.horizontal, 8)
                        }
                    }
                    Text(step.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(step.detail)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.trailing, 18)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - What matters most

/// Permutation importance, summarised: the three input groups as one share bar (all inputs)
/// and the four strongest inputs in two columns.
private struct ModelImportanceSection: View {
    let meta: MLMeta

    private static let groups = ["person_protection", "vehicle_crash", "road_time"]
    private static let groupColors: [String: Color] = [
        "road_time": Theme.cyan, "vehicle_crash": Theme.violet, "person_protection": Theme.amber,
    ]
    static let shownCount = 4

    var body: some View {
        let importance = meta.featureImportance ?? [:]
        let ranked = meta.features
            .map { (key: $0, value: importance[$0] ?? 0, group: meta.group(of: $0) ?? "road_time") }
            .sorted { $0.value > $1.value }
        let total = max(ranked.map(\.value).reduce(0, +), 1e-9)
        let share = Dictionary(uniqueKeysWithValues: Self.groups.map { g in
            (g, ranked.filter { $0.group == g }.map(\.value).reduce(0, +) / total)
        })
        let shown = Array(ranked.prefix(Self.shownCount))
        let top = max(shown.first?.value ?? 1, 1e-9)
        let perColumn = (shown.count + 1) / 2

        GlassSection(title: tr("model.feat.importanceTitle"),
                     subtitle: String(format: tr("about.feat.subtitle"), meta.features.count)) {
            VStack(alignment: .leading, spacing: 18) {
                groupShares(share)

                Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 0) {
                    ForEach(0..<perColumn, id: \.self) { row in
                        if row > 0 {
                            GridRow {
                                ListDivider(inset: 30)
                                ListDivider(inset: 30)
                            }
                        }
                        GridRow {
                            ForEach([row, row + perColumn], id: \.self) { index in
                                if shown.indices.contains(index) {
                                    let item = shown[index]
                                    importanceRow(item.key, value: item.value / total, ratio: item.value / top,
                                                  rank: index + 1, color: Self.groupColors[item.group] ?? .white)
                                } else {
                                    Color.clear.frame(height: 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// All inputs at once: one bar split by group, with each group's share beneath.
    private func groupShares(_ share: [String: Double]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                HStack(spacing: 3) {
                    ForEach(Self.groups, id: \.self) { g in
                        Capsule()
                            .fill(Self.groupColors[g] ?? .white)
                            .frame(width: max(6, (geo.size.width - 6) * CGFloat(share[g] ?? 0)))
                    }
                }
            }
            .frame(height: 8)
            .environment(\.layoutDirection, .leftToRight)

            HStack(spacing: 18) {
                ForEach(Self.groups, id: \.self) { g in
                    HStack(spacing: 6) {
                        Circle().fill(Self.groupColors[g] ?? .white).frame(width: 7, height: 7)
                        Text(tr("model.feat.group." + g))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.inkSecondary)
                        Text(Fmt.percent(share[g] ?? 0, digits: 0))
                            .font(Theme.Typeface.metric(11.5, weight: .bold))
                            .foregroundStyle(Theme.ink)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func importanceRow(_ key: String, value: Double, ratio: Double, rank: Int, color: Color) -> some View {
        HStack(spacing: 10) {
            Text("\(rank)")
                .font(Theme.Typeface.metric(11, weight: .semibold))
                .foregroundStyle(Theme.inkTertiary)
                .frame(width: 20, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: FeatureLabels.icon(key))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(width: 16)
                    Text(FeatureLabels.title(key))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(Fmt.percent(value, digits: 0))
                        .font(Theme.Typeface.metric(12.5, weight: .bold))
                        .foregroundStyle(Theme.ink)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.07))
                        Capsule()
                            .fill(color)
                            .frame(width: max(4, g.size.width * min(1, max(0, ratio))))
                    }
                }
                .frame(height: 4)
                .environment(\.layoutDirection, .leftToRight)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Wrapping row layout for chips, following the surrounding language's reading direction.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (index, view) in subviews.enumerated() {
            // A long translated chip must wrap inside the available card width.
            let size = view.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            let gap = row.items.isEmpty ? 0 : spacing
            if !row.items.isEmpty, row.width + gap + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append((index, size))
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = rows(for: subviews, width: width)
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(rows.count - 1, 0)) * spacing
        return CGSize(width: width.isFinite ? width : (rows.map(\.width).max() ?? 0), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(for: subviews, width: bounds.width)
        var y = bounds.minY
        for row in rows {
            var offset: CGFloat = 0
            for item in row.items {
                // Layout coordinates are logical; SwiftUI mirrors placement for RTL.
                let x = bounds.minX + offset
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(item.size)
                )
                offset += item.size.width + spacing
            }
            y += row.height + spacing
        }
    }
}
