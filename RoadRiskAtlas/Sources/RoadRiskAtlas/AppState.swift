import Foundation
import SwiftUI
import Combine

enum AppTab: String, CaseIterable, Identifiable {
    // New tabs go last, so the existing ⌘1… shortcuts keep their numbers.
    case globe, compare, predict, insights, model, video
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .globe: return "globe.europe.africa.fill"
        case .compare: return "square.split.2x1.fill"
        case .predict: return "waveform.path.ecg.rectangle.fill"
        case .insights: return "chart.bar.xaxis"
        case .model: return "cpu.fill"
        case .video: return "play.rectangle.fill"
        }
    }
}

@MainActor
final class HoverState: ObservableObject {
    @Published var hovered: (iso: String, point: CGPoint)?
}

@MainActor
final class AppState: ObservableObject {
    // MARK: Navigation & preferences
    @Published var tab: AppTab = .globe {
        didSet {
            globe?.setActive(tab == .globe)
            if tab != .globe {
                if isPlaying { isPlaying = false }
                refreshTask?.cancel()
            } else if globeNeedsRefresh {
                scheduleGlobeRefresh()
            }
        }
    }
    @Published var isSidebarCompact = false
    @Published var isRankingCollapsed = false
    @Published var isControlPanelCollapsed = false
    @Published var lang: AppLanguage {
        didSet {
            AppLanguage.current = lang
            UserDefaults.standard.set(lang.rawValue, forKey: "language")
        }
    }

    // MARK: Data
    @Published private(set) var world: WorldStats?
    /// US CRSS national estimates for the Insights screen (tools/prepare_us_stats.py).
    @Published private(set) var crashStats: CrashStats?
    @Published private(set) var loadError: String?
    private(set) var geoIndex: GeoIndex?
    private(set) var countryByISO: [String: Country] = [:]
    private(set) var ranked: [(country: Country, value: Double)] = []
    private(set) var rankByISO: [String: Int] = [:]
    private(set) var worldDeaths: Double = 0

    // MARK: Globe state
    @Published var mapMode: MapMode = .threeD {
        didSet {
            guard mapMode != oldValue else { return }
            globe?.setMapMode(mapMode)
        }
    }
    @Published var metric: Metric = .rate {
        didSet {
            guard metric != oldValue else { return }
            rebuildRankingCache()
            scheduleGlobeRefresh()
        }
    }
    @Published var yearIndex: Int = 0 {
        didSet {
            if yearIndex != oldValue {
                rebuildRankingCache()
                scheduleGlobeRefresh()
            }
        }
    }
    @Published var showBars = true { didSet { globe?.setBarsVisible(showBars) } }
    @Published var autoRotate = true { didSet { globe?.setAutoRotate(autoRotate) } }
    @Published private(set) var selectedISO: String?
    let hoverState = HoverState()
    @Published var search = ""
    @Published var isPlaying = false { didSet { isPlaying ? startPlaying() : stopPlaying() } }

    // MARK: Comparison state (kept here so it survives switching tabs)
    @Published var compareA = "SAU"
    @Published var compareB = "GBR"
    @Published var compareYearIndex = 0

    private(set) var globe: GlobeController?
    private var refreshTask: Task<Void, Never>?
    private var globeNeedsRefresh = false
    private var playTimer: Timer?
    private var isLoading = false

    let engine = MLEngine()
    let predictor = PredictorModel()
    let scenarioRisks = ScenarioRiskModel()
    let video = VideoModel()
    private var engineObserver: AnyCancellable?
    private var engineStateObserver: AnyCancellable?

    init() {
        let saved = UserDefaults.standard.string(forKey: "language").flatMap(AppLanguage.init(rawValue:))
        let initial = saved ?? .ar
        lang = initial
        AppLanguage.current = initial
        // Forward engine changes so views that only observe AppState also refresh.
        engineObserver = engine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        // Published emits before assignment. Hop to the actor so scheduling sees
        // the new state; stop/restart also cancels predictions while their tab is hidden.
        engineStateObserver = engine.$state.removeDuplicates().sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.predictor.schedule(engine: self.engine)
                self.scenarioRisks.refresh(engine: self.engine, modelKey: self.engine.meta?.modelSha256 ?? "")
            }
        }
    }

    // MARK: Loading

    static func dataURL(_ name: String) -> URL? {
        let fm = FileManager.default
        var dirs: [URL] = []
        if let env = ProcessInfo.processInfo.environment["RRA_DATA"] { dirs.append(URL(fileURLWithPath: env)) }
        if let res = Bundle.main.resourceURL {
            dirs.append(res.appendingPathComponent("data"))
            dirs.append(res)
        }
        // Fallback when running directly from Xcode / SwiftPM in the workspace
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // RoadRiskAtlas
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // RoadRiskAtlas package root
        dirs.append(sourceRoot.appendingPathComponent("Resources/data"))
        return dirs.map { $0.appendingPathComponent(name) }.first { fm.fileExists(atPath: $0.path) }
    }

    func load() async {
        guard world == nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        loadError = nil
        do {
            guard let statsURL = Self.dataURL("world_stats.json"), let geoURL = Self.dataURL("world_geo.json") else {
                loadError = tr("err.dataMissing"); return
            }
            let statsFile = Self.dataURL("us_stats.json")
            let result = try await Task.detached(priority: .userInitiated) { () -> (WorldStats, GeoIndex, CrashStats?) in
                let dec = JSONDecoder()
                let w = try dec.decode(WorldStats.self, from: Data(contentsOf: statsURL))
                let g = try dec.decode([GeoCountry].self, from: Data(contentsOf: geoURL))
                let u = try statsFile.map { try dec.decode(CrashStats.self, from: Data(contentsOf: $0)) }
                // Building the polygon index allocates thousands of point arrays;
                // keep it with JSON decoding rather than blocking the first screen.
                return (w, GeoIndex(countries: g), u)
            }.value
            try Task.checkCancellation()
            world = result.0
            crashStats = result.2
            countryByISO = Dictionary(uniqueKeysWithValues: result.0.countries.map { ($0.iso, $0) })
            let index = result.1
            geoIndex = index
            yearIndex = max(0, result.0.years.count - 1)
            compareYearIndex = yearIndex
            rebuildRankingCache()

            let controller = GlobeController(geo: index, countries: result.0.countries)
            controller.onSelect = { [weak self] iso in
                Task { @MainActor in self?.select(iso, fly: iso != nil) }
            }
            controller.onHover = { [weak self] iso, point in
                Task { @MainActor in
                    guard let self else { return }
                    if let iso, let point {
                        if let prev = self.hoverState.hovered,
                           prev.iso == iso,
                           hypot(point.x - prev.point.x, point.y - prev.point.y) < 4 {
                            return
                        }
                        self.hoverState.hovered = (iso, point)
                    } else if self.hoverState.hovered != nil {
                        self.hoverState.hovered = nil
                    }
                }
            }
            globe = controller
            controller.setMapMode(mapMode)
            controller.setAutoRotate(autoRotate)
            controller.setActive(tab == .globe)
            controller.focus(lat: 22, lon: 20, distance: 6.2)
            refreshGlobeNow()
            objectWillChange.send()
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Queries

    var years: [Int] { world?.years ?? [] }
    var year: Int { years.indices.contains(yearIndex) ? years[yearIndex] : (world?.latestYear ?? 0) }

    func value(_ c: Country, metric: Metric? = nil, at index: Int? = nil) -> Double? {
        let m = metric ?? self.metric
        let i = index ?? yearIndex
        switch m {
        case .rate: return c.rate.indices.contains(i) ? c.rate[i] : nil
        case .deaths: return c.deaths.indices.contains(i) ? c.deaths[i] : nil
        case .change:
            guard c.rate.indices.contains(i), let now = c.rate[i], let first = c.rate.first ?? nil, first > 0 else { return nil }
            return (now - first) / first * 100
        }
    }

    var scale: MetricScale { MetricScale(metric: metric) }

    func rebuildRankingCache() {
        guard let world else {
            ranked = []
            rankByISO = [:]
            worldDeaths = 0
            return
        }
        let sorted = world.countries.compactMap { c in value(c).map { (c, $0) } }.sorted { $0.1 > $1.1 }
        ranked = sorted
        var dict: [String: Int] = [:]
        dict.reserveCapacity(sorted.count)
        for (idx, item) in sorted.enumerated() {
            dict[item.0.iso] = idx + 1
        }
        rankByISO = dict
        worldDeaths = world.countries.reduce(0) { $0 + (value($1, metric: .deaths) ?? 0) }
    }

    func rank(of iso: String) -> Int? {
        rankByISO[iso]
    }

    var globalRate: Double? {
        guard let g = world?.aggregates["GLOBAL"], g.indices.contains(yearIndex) else { return nil }
        return g[yearIndex]
    }

    var selectedCountry: Country? { selectedISO.flatMap { countryByISO[$0] } }

    var filteredRanking: [(country: Country, value: Double)] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return ranked }
        return ranked.filter {
            $0.country.localizedName.lowercased().contains(q) || $0.country.name.lowercased().contains(q) || $0.country.iso.lowercased() == q
        }
    }

    // MARK: Actions

    func select(_ iso: String?, fly: Bool = true) {
        let target = (iso != nil && countryByISO[iso!] != nil) ? iso : (iso == nil ? nil : selectedISO)
        guard target != selectedISO else {
            globe?.setSelected(target, flyTo: fly && target != nil)
            return
        }
        // Only the card appearing or disappearing animates. Moving between countries swaps
        // the content in place, so panels, charts and glass lenses don't all re-animate at once.
        var transaction = Transaction()
        transaction.disablesAnimations = selectedISO != nil && target != nil
        withTransaction(transaction) {
            selectedISO = target
        }
        globe?.setSelected(target, flyTo: fly && target != nil)
    }

    func scheduleGlobeRefresh() {
        globeNeedsRefresh = true
        refreshTask?.cancel()
        guard tab == .globe else { return }
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 35_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshGlobeNow()
        }
    }

    func refreshGlobeNow() {
        guard let world, let globe else { return }
        globeNeedsRefresh = false
        let scale = self.scale
        var fills: [String: RGB] = [:]
        var bars: [BarItem] = []
        for c in world.countries {
            guard let v = value(c) else { continue }
            let rgb = scale.rgb(v)
            fills[c.iso] = rgb
            bars.append(BarItem(iso: c.iso, lat: c.lat, lon: c.lon, t: pow(scale.normalized(v), 1.1), color: rgb))
        }
        globe.setFills(fills)
        globe.setBars(bars, visible: showBars)
    }

    // MARK: Playback

    private func startPlaying() {
        stopPlaying()
        if yearIndex >= years.count - 1 { yearIndex = 0 }
        playTimer = Timer.scheduledTimer(withTimeInterval: 0.85, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.yearIndex >= self.years.count - 1 { self.isPlaying = false } else { self.yearIndex += 1 }
            }
        }
    }

    private func stopPlaying() {
        playTimer?.invalidate()
        playTimer = nil
    }
}
