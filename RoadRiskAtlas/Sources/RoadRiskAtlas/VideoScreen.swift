import SwiftUI

/// Short crash clips read on this Mac: the impact is found from the motion, the scene from Apple's
/// Vision framework, and the model behind the Predict screen gives the severity and its drivers.
/// The layout follows Predict: results on the leading side, a glass inspector of clips trailing.
extension Notification.Name {
    /// Posted by `--snapshot` with a section id from `VideoScreen.snapshotSections`.
    static let videoScrollTo = Notification.Name("VideoScreen.scrollTo")
}

struct VideoScreen: View {
    static let snapshotSections = ["whatif", "result", "readings", "lessons"]

    @EnvironmentObject var app: AppState
    @ObservedObject var model: VideoModel
    @State private var dropTargeted = false
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The model whose figures the library shows.
    private var libraryKey: String { "\(app.engine.isReady)|\(app.engine.meta?.modelSha256 ?? "")" }
    private var stateKey: String { model.inputKey + "|\(model.phase == .done)|\(app.engine.isReady)" }

    var body: some View {
        ZStack {
            ScreenBackground()
            HStack(alignment: .top, spacing: 18) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                            header.id("top")
                            clipSection
                            if model.phase == .done, let findings = model.findings {
                                results(findings)
                            }
                        }
                        .padding(.leading, Theme.Spacing.gutter)
                        .padding(.top, 34)
                        .padding(.bottom, 32)
                    }
                    .scrollIndicators(.never)
                    .onReceive(NotificationCenter.default.publisher(for: .videoScrollTo)) { note in
                        if let id = note.object as? String { proxy.scrollTo(id, anchor: .top) }
                    }
                }
                VideoLibrary(model: model, base: Baselines(meta: app.engine.meta))
                    .frame(width: ScenarioLibrary.width)
                    .padding(.top, 38)
                    .padding(.bottom, 16)
                    .padding(.trailing, 14)
            }

            if isExpanded, let clip = model.clip {
                VideoExpandedOverlay(model: model, clip: clip) {
                    withAnimation(reduceMotion ? nil : Theme.fluidSpring) { isExpanded = false }
                }
                .zIndex(50)
            }

            if dropTargeted { dropHighlight.zIndex(60) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            isExpanded = false
            model.open(file: url)
            return true
        } isTargeted: { dropTargeted = $0 }
        .onChange(of: stateKey) { _, _ in model.schedule(engine: app.engine) }
        .onChange(of: libraryKey) { _, _ in scoreLibrary() }
        .onAppear {
            // Start on a clip where nobody was reported badly hurt.
            if model.clip == nil, let first = VideoExample.all.first(where: { $0.reportedHarm == nil }) { model.open(first) }
            model.schedule(engine: app.engine)
            scoreLibrary()
        }
        .onDisappear {
            isExpanded = false
            model.player.pause()
        }
    }

    private func scoreLibrary() {
        model.scoreLibrary(engine: app.engine, modelKey: app.engine.meta?.modelSha256 ?? "")
    }

    private var header: some View {
        ScreenHeader(title: tr("video.title")) {
            Text(tr("video.subtitle"))
                .font(Theme.Typeface.body)
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)
        } trailing: {
            EmptyView()
        }
    }

    // MARK: The Liquid Glass Video Theater & Verdict

    @ViewBuilder
    private var clipSection: some View {
        if let clip = model.clip {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: Theme.Spacing.header) {
                    SectionHeader(title: clip.title, subtitle: clip.example?.sourceNote, subtitleLines: 4) {
                        EmptyView()
                    }

                    // Unified Liquid Glass Video Theater: cinema player + synchronized motion curve + key stills.
                    GlassCard(padding: 12, radius: Theme.Radius.hero, variant: .regular) {
                        VStack(alignment: .leading, spacing: 10) {
                            VideoPlayerStage(
                                model: model,
                                playhead: model.playhead,
                                isExpanded: false,
                                suspendLiveLayer: isExpanded,
                                cornerRadius: 18
                            ) {
                                withAnimation(reduceMotion ? nil : Theme.fluidSpring) { isExpanded = true }
                            }
                            .frame(maxHeight: 424)

                            theaterDock
                        }
                    }
                }

                if model.phase == .done, model.findings != nil {
                    verdict(for: clip)
                }
            }
        }
    }

    @ViewBuilder
    private var theaterDock: some View {
        switch model.phase {
        case .analyzing(let progress):
            AnalysisProgress(progress: progress)
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.fillSubtle)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.75)
                )

        case .failed(let key):
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("video.err.title")).font(.system(size: 13, weight: .semibold))
                    Text(tr(key)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .foregroundStyle(Theme.ink)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.fillSubtle)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.75)
            )

        case .done:
            if let findings = model.findings {
                VStack(alignment: .leading, spacing: 10) {
                    // Recessed motion & impact strip synced directly beneath the player
                    VStack(alignment: .leading, spacing: 8) {
                        ImpactSummary(findings: findings, vehicles: model.values["vehicles_involved"],
                                      camera: model.clip?.example?.camera) { model.replayImpact() }
                        MotionTimeline(findings: findings, playhead: model.playhead) { model.seek(to: $0) }
                        if findings.impactTime == nil {
                            note(tr("video.impact.noneDetail"))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Theme.fillSubtle)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.75)
                    )

                    if !model.keyFrames.isEmpty {
                        KeyFrameStrip(frames: model.keyFrames, playhead: model.playhead) {
                            model.seek(to: $0)
                        }
                    }
                }
            }

        case .idle:
            EmptyView()
        }
    }

    /// The severity verdict card directly below the Video Theater once the model responds.
    @ViewBuilder
    private func verdict(for clip: VideoModel.Clip) -> some View {
        if app.engine.isReady {
            if let result = model.result {
                ClipVerdict(prediction: result, base: Baselines(meta: app.engine.meta),
                            outcome: clip.example?.outcome, busy: model.busy)
            } else if model.error == nil {
                ClipVerdictPending()
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.inkTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Results

    @ViewBuilder
    private func results(_ findings: VideoFindings) -> some View {
        if let result = model.result, !model.whatIfs.isEmpty {
            WhatIfSection(results: model.whatIfs, now: result.severeProbability).id("whatif")
        }
        VStack(alignment: .leading, spacing: Theme.Spacing.section) {
            if let drivers = model.result?.riskDrivers {
                RiskDriversCard(drivers: drivers, showsNote: false)
            }
            answer
        }
        .id("result")
        VideoReadings(model: model, findings: findings).id("readings")
        if let kmh = findings.overlaySpeedKmh, kmh > 0 {
            StoppingDistanceSection(distance: StoppingDistance(kmh: kmh, road: .init(surface: model.values["surface"])))
        }
        CrashLessonsSection(lesson: CrashLesson(values: model.values)).id("lessons")
        VideoFootnote()
    }

    @ViewBuilder
    private var answer: some View {
        switch app.engine.state {
        case .ready:
            if let result = model.result {
                GlassSection(title: tr("video.levels.title")) {
                    InjuryLevelsGrid(prediction: result, base: Baselines(meta: app.engine.meta))
                }
            } else if let error = model.error {
                GlassCard {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        default:
            EngineStatusCard()
        }
    }

    private var dropHighlight: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.8, dash: [8, 6]))
                .padding(14)

            VStack(spacing: 10) {
                Image(systemName: "film.stack")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Color.white.opacity(0.10)))
                Text(tr("video.drop.title"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Text(tr("video.drop.detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
            .nativeLiquidGlass(variant: .regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

private struct AnalysisProgress: View {
    let progress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(tr("video.analyzing"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(verbatim: ltrIsolated("\(Int((progress * 100).rounded()))%"))
                    .font(Theme.Typeface.metric(12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }

            // Monochrome glowing Liquid Glass progress rule matching GlassKPITile.bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: max(6, geo.size.width * min(1, max(0, progress))))
                        .animation(.easeOut(duration: 0.16), value: progress)
                }
            }
            .frame(height: 5)
            .environment(\.layoutDirection, .leftToRight)

            Text(tr("video.analyzing.detail"))
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkTertiary)
        }
    }
}

private struct VideoFootnote: View {
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.inkTertiary)
                .padding(.top, 1)
            Text(tr("video.footnote"))
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Spacing.headerInset)
    }
}
