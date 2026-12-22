import SwiftUI
import AppKit

/// Configure each SwiftUI window when its content is attached, including windows
/// created after applicationDidFinishLaunching. This view paints no backing layer.
struct TransparentWindowBackground: NSViewRepresentable {
    final class WindowObserver: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.backgroundColor = .black
            window.isOpaque = true
            window.titlebarAppearsTransparent = true
        }
    }

    func makeNSView(context: Context) -> WindowObserver { WindowObserver() }
    func updateNSView(_ nsView: WindowObserver, context: Context) {}
}

@main
struct RoadRiskAtlasApp: App {
    @StateObject private var app = AppState()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("AccidentIQ") {
            RootView()
                .environmentObject(app)
                .environment(\.locale, Locale(identifier: "en_US"))
                .preferredColorScheme(.dark)
                .frame(minWidth: 1180, minHeight: 740)
                .task {
                    await delegate.bakeFindingsIfRequested()
                    delegate.engine = app.engine
                    await app.load()
                    await app.engine.start()
                    delegate.openTabIfRequested(app)
                    delegate.snapshotIfRequested(app)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu(tr("menu.view")) {
                ForEach(Array(AppTab.allCases.enumerated()), id: \.element.id) { i, t in
                    Button(tr("tab." + t.rawValue)) { app.tab = t }
                        .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
                }
                Divider()
                Button(tr("globe.mode.3d")) { app.mapMode = .threeD }
                    .keyboardShortcut("3", modifiers: [.command, .option])
                Button(tr("globe.mode.2d")) { app.mapMode = .twoD }
                    .keyboardShortcut("2", modifiers: [.command, .option])
                Divider()
                Button(tr("lang.switch")) { app.lang = app.lang == .ar ? .en : .ar }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var engine: MLEngine?

    static func loadAppIcon() -> NSImage? {
        if let named = NSImage(named: "AppIcon") { return named }
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("AppIcon.icns"))
            candidates.append(res.appendingPathComponent("AppIcon-1024.png"))
        }
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(sourceRoot.appendingPathComponent("Resources/AppIcon.icns"))
        candidates.append(sourceRoot.appendingPathComponent("Resources/AppIcon-1024.png"))
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let img = NSImage(contentsOf: url) { return img }
        }
        return nil
    }

    private func applyAppIcon() {
        guard let icon = Self.loadAppIcon() else { return }
        NSApp.applicationIconImage = icon
        NSApp.dockTile.display()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        applyAppIcon()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        applyAppIcon()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        engine?.stop()
    }

    /// `--tab <name>` (with an optional `--lang`) opens on that tab and stays running, so the
    /// live Liquid Glass can be checked by eye or with `screencapture -l`.
    @MainActor
    func openTabIfRequested(_ app: AppState) {
        let args = CommandLine.arguments
        guard !args.contains("--snapshot"),
              let i = args.firstIndex(of: "--tab"), i + 1 < args.count,
              let tab = AppTab(rawValue: args[i + 1]) else { return }
        if let l = args.firstIndex(of: "--lang"), l + 1 < args.count, let lang = AppLanguage(rawValue: args[l + 1]) {
            app.lang = lang
        }
        app.tab = tab
        // Optional clip and section for live checks of the video tab: --clip pileup, --section readings.
        if let c = args.firstIndex(of: "--clip"), c + 1 < args.count,
           let example = VideoExample.all.first(where: { $0.id == args[c + 1] }) { app.video.open(example) }
        if let s = args.firstIndex(of: "--section"), s + 1 < args.count {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                NotificationCenter.default.post(name: .videoScrollTo, object: args[s + 1])
            }
        }
        // Optional globe states for live visual checks: --map 2d, --norotate, --select ISO, --play,
        // --focus lat lon distance, --metric rate|deaths|change.
        if args.contains("--norotate") { app.autoRotate = false }
        if let m = args.firstIndex(of: "--metric"), m + 1 < args.count, let metric = Metric(rawValue: args[m + 1]) {
            app.metric = metric
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if args.contains("--map"), let m = args.firstIndex(of: "--map"), m + 1 < args.count, args[m + 1] == "2d" {
                app.mapMode = .twoD
            }
            if let s = args.firstIndex(of: "--select"), s + 1 < args.count { app.select(args[s + 1]) }
            if args.contains("--play") { app.isPlaying = true }
            if let f = args.firstIndex(of: "--focus"), f + 3 < args.count,
               let lat = Double(args[f + 1]), let lon = Double(args[f + 2]), let d = Double(args[f + 3]) {
                app.globe?.focus(lat: lat, lon: lon, distance: d)
            }
        }
    }

    /// `--bake-findings` reads the bundled clips into `Resources/videos/findings.json` and quits.
    /// Clips already stored are kept; add `--all` after changing the analyzer.
    func bakeFindingsIfRequested() async {
        let args = CommandLine.arguments
        guard args.contains("--bake-findings") else { return }
        do {
            try await VideoFindingsStore.bake(all: args.contains("--all"))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("Could not store the clip findings: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    /// `--snapshot <dir>` renders every screen to PNG files and quits. Used for visual checks.
    @MainActor
    func snapshotIfRequested(_ app: AppState) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let l = args.firstIndex(of: "--lang"), l + 1 < args.count { app.lang = AppLanguage(rawValue: args[l + 1]) ?? .ar }
        if args.contains("--compact") { app.isSidebarCompact = true }
        if let m = args.firstIndex(of: "--metric"), m + 1 < args.count, let metric = Metric(rawValue: args[m + 1]) {
            app.metric = metric
        }
        // Exercise the same layout at the minimum and default window sizes during visual checks.
        if let s = args.firstIndex(of: "--size"), s + 2 < args.count,
           let width = Double(args[s + 1]), let height = Double(args[s + 2]),
           width.isFinite, height.isFinite {
            NSApp.windows.first(where: { $0.isVisible })?.setContentSize(
                NSSize(width: max(1180, width), height: max(740, height))
            )
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if args.contains("--video-only") {
                await Self.captureVideoScreens(to: dir, app: app)
                engine?.stop()
                exit(0)
            }
            if let sel = args.firstIndex(of: "--select"), sel + 1 < args.count { app.select(args[sel + 1]) }
            if let z = args.firstIndex(of: "--focus"), z + 2 < args.count, let lat = Double(args[z + 1]), let lon = Double(args[z + 2]) {
                app.globe?.focus(lat: lat, lon: lon, distance: 1.9)
            }
            for tab in AppTab.allCases {
                app.tab = tab
                try? await Task.sleep(nanoseconds: tab == .globe ? 3_500_000_000 : 1_500_000_000)
                Self.capture(to: dir.appendingPathComponent("\(tab.rawValue).png"), app: app)
            }
            // The comparison page scrolls; capture each section below the fold too.
            app.tab = .compare
            try? await Task.sleep(nanoseconds: 600_000_000)
            for section in CompareScreen.snapshotSections {
                NotificationCenter.default.post(name: .compareScrollTo, object: section)
                try? await Task.sleep(nanoseconds: 900_000_000)
                Self.capture(to: dir.appendingPathComponent("compare_\(section).png"), app: app)
            }
            app.tab = .globe
            app.isSidebarCompact = true
            try? await Task.sleep(nanoseconds: 800_000_000)
            Self.capture(to: dir.appendingPathComponent("globe_compact.png"), app: app)
            app.isSidebarCompact = false
            app.select(nil)
            app.globe?.resetCamera()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            Self.capture(to: dir.appendingPathComponent("globe_unselected.png"), app: app)
            app.isRankingCollapsed = true
            try? await Task.sleep(nanoseconds: 500_000_000)
            Self.capture(to: dir.appendingPathComponent("globe_ranking_collapsed.png"), app: app)
            app.isRankingCollapsed = false
            // Predict with scenarios from two other groups of the list.
            app.tab = .predict
            for (id, file) in [("nightPedestrian", "predict_pedestrian.png"), ("schoolBus", "predict_school_bus.png")] {
                if let preset = PredictorModel.presets.first(where: { $0.id == id }) {
                    app.predictor.apply(preset)
                }
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                Self.capture(to: dir.appendingPathComponent(file), app: app)
            }
            app.predictor.reset()
            app.tab = .globe
            try? await Task.sleep(nanoseconds: 800_000_000)
            app.mapMode = .twoD
            app.globe?.resetCamera()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            Self.capture(to: dir.appendingPathComponent("globe_2d.png"), app: app)
            // Close-up of the selected country on the flat map, to check selection rendering.
            if let sel = args.firstIndex(of: "--select"), sel + 1 < args.count, let c = app.countryByISO[args[sel + 1]] {
                app.select(c.iso, fly: false)
                app.globe?.focus(lat: c.lat, lon: c.lon, distance: 1.1)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                Self.capture(to: dir.appendingPathComponent("globe_2d_selected.png"), app: app)
            }
            await Self.captureVideoScreens(to: dir, app: app)
            engine?.stop()
            exit(0)
        }
    }

    /// Two bundled clips, once each analysis and prediction are in, at the top of the page and at
    /// each section below the fold.
    @MainActor
    static func captureVideoScreens(to dir: URL, app: AppState) async {
        app.tab = .video
        for id in ["rearEndTruck", "fallenPedestrian", "sedanPedestrian"] {
            guard let example = VideoExample.all.first(where: { $0.id == id }) else { continue }
            app.video.open(example)
            for _ in 0..<120 {
                if app.video.phase == .done, app.video.result != nil || !app.engine.isReady, !app.video.busy { break }
                if case .failed = app.video.phase { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            NotificationCenter.default.post(name: .videoScrollTo, object: "top")
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            capture(to: dir.appendingPathComponent("video_\(id).png"), app: app)
            for section in VideoScreen.snapshotSections {
                NotificationCenter.default.post(name: .videoScrollTo, object: section)
                try? await Task.sleep(nanoseconds: 900_000_000)
                capture(to: dir.appendingPathComponent("video_\(id)_\(section).png"), app: app)
            }
        }
    }

    @MainActor
    static func capture(to url: URL, app: AppState? = nil) {
        guard let window = NSApp.windows.first(where: { $0.isVisible }),
              let view = window.contentView else { return }

        var globeSnap: NSImage? = nil
        var rectInContent: NSRect = .zero
        if let app, app.tab == .globe, let globeView = app.globe?.view, globeView.window != nil {
            globeSnap = globeView.snapshot()
            rectInContent = view.convert(globeView.bounds, from: globeView)
            globeView.isHidden = true
        }

        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            if let app, let globeView = app.globe?.view { globeView.isHidden = false }
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let app, let globeView = app.globe?.view {
            globeView.isHidden = false
        }

        let outImage = NSImage(size: view.bounds.size)
        outImage.lockFocus()
        if let globeSnap {
            globeSnap.draw(in: rectInContent, from: .zero, operation: .sourceOver, fraction: 1.0)
        }
        let uiImage = NSImage(size: view.bounds.size)
        uiImage.addRepresentation(rep)
        uiImage.draw(in: view.bounds, from: .zero, operation: .sourceOver, fraction: 1.0)
        outImage.unlockFocus()

        if let tiff = outImage.tiffRepresentation,
           let outRep = NSBitmapImageRep(data: tiff) {
            try? outRep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}
