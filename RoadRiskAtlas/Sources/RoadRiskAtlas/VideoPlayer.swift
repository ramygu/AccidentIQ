import AppKit
import AVFoundation
import SwiftUI

/// Compact tabular timecode for short crash clips ("0:06.2", "1:12.4").
enum VideoTimecode {
    static func format(_ seconds: Double) -> String {
        let clamped = seconds.isFinite ? max(0, seconds) : 0
        let mins = Int(clamped) / 60
        let rem = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, rem)
    }

    static func rateLabel(_ rate: Float) -> String {
        if abs(rate - 1.0) < 0.01 { return "1×" }
        if abs(rate - 0.5) < 0.01 { return "0.5×" }
        if abs(rate - 0.25) < 0.01 { return "0.25×" }
        if abs(rate - 1.5) < 0.01 { return "1.5×" }
        return String(format: "%.2g×", rate)
    }
}

/// Hardware-accelerated borderless video surface backed directly by `AVPlayerLayer`.
struct RawPlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    final class LayerView: NSView {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            wantsLayer = true
        }

        override func makeBackingLayer() -> CALayer {
            let playerLayer = AVPlayerLayer()
            playerLayer.videoGravity = .resizeAspect
            playerLayer.backgroundColor = NSColor.clear.cgColor
            playerLayer.needsDisplayOnBoundsChange = true
            return playerLayer
        }

        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: LayerView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }

    static func dismantleNSView(_ view: LayerView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

/// Bespoke macOS Liquid Glass video player tailored for crash-clip inspection:
/// borderless 16:9 stage, floating top Liquid Glass HUD (impact jump + speed/audio/expand cluster),
/// and a bottom Liquid Glass transport dock with an impact-marked scrubber.
struct VideoPlayerStage: View {
    @ObservedObject var model: VideoModel
    @ObservedObject var playhead: Playhead
    var isExpanded = false
    /// When the expanded theater overlay owns the live `AVPlayerLayer`, the inline stage keeps a still backing.
    var suspendLiveLayer = false
    var cornerRadius: CGFloat = 18
    let onToggleExpand: () -> Void

    @State private var isHovering = false
    @State private var isScrubbing = false
    @State private var chromeVisible = true
    @State private var speedHovering = false
    @State private var hideTask: Task<Void, Never>?
    @State private var flashIcon: String?
    @State private var flashTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveDuration: Double {
        let dur = max(playhead.duration, model.findings?.duration ?? 0, model.clip?.example?.seconds ?? 0)
        return max(dur, 0.1)
    }

    private var showChrome: Bool {
        !playhead.isPlaying || isHovering || isScrubbing || chromeVisible || reduceMotion
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            Color.black

            // Backing poster frame prevents a black flash on initial load and keeps in-process
            // snapshots legible where GPU-backed video surfaces cannot be sampled.
            if let poster = playhead.posterFrame {
                Image(decorative: poster, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }

            if !suspendLiveLayer {
                RawPlayerSurface(player: model.player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Click canvas to play/pause; double-click to expand.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onToggleExpand() }
                .onTapGesture(count: 1) {
                    model.togglePlay()
                    triggerFlash(playhead.isPlaying ? "pause.fill" : "play.fill")
                }

            // Delicate top & bottom scrims keep floating Liquid Glass controls legible over bright footage.
            if showChrome {
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.black.opacity(0.46), Color.black.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 68)
                    Spacer(minLength: 0)
                    LinearGradient(
                        colors: [Color.black.opacity(0.0), Color.black.opacity(0.62)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 92)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // Brief center feedback pulse on click-to-play/pause; leaves resting frames unobstructed.
            if let flashIcon {
                Image(systemName: flashIcon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .nativeLiquidGlass(variant: .regular, in: Circle())
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }

            // Floating Liquid Glass HUD & Transport Dock
            VStack(spacing: 0) {
                topHUD
                Spacer(minLength: 0)
                transportDock
            }
            .padding(12)
            .opacity(showChrome ? 1 : 0)
            .offset(y: showChrome || reduceMotion ? 0 : 6)
            .allowsHitTesting(showChrome)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.18), Color.white.opacity(0.06)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.8
            )
            .allowsHitTesting(false)
        )
        .onHover { hovering in
            isHovering = hovering
            if hovering {
                revealChrome()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: playhead.isPlaying) { _, playing in
            if playing {
                scheduleAutoHide()
            } else {
                revealChrome()
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: showChrome)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("video.title"))
    }

    // MARK: Top HUD

    /// Both capsules share one height, so they sit on one line over the picture.
    private static let hudHeight: CGFloat = 34

    /// Two separate lenses. They must not share a `GlassEffectContainer`: it draws its lenses above
    /// `nativeLiquidGlass` content and washes the labels out.
    private var topHUD: some View {
        HStack(alignment: .center, spacing: 8) {
            leadingBadge
            Spacer(minLength: 8)
            trailingCluster
        }
    }

    @ViewBuilder
    private var leadingBadge: some View {
        switch model.phase {
        case .analyzing(let progress):
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.mini)
                Text(tr("video.analyzing"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(verbatim: ltrIsolated("\(Int((progress * 100).rounded()))%"))
                    .font(Theme.Typeface.metric(11, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.horizontal, 13)
            .frame(height: Self.hudHeight)
            .nativeLiquidGlass(variant: .regular, in: Capsule())

        case .done:
            if let findings = model.findings {
                if let impact = findings.impactTime {
                    let nearImpact = abs(playhead.time - impact) < 0.45
                    ImpactJumpPill(
                        impactTime: impact,
                        height: Self.hudHeight,
                        isNearImpact: nearImpact,
                        action: { model.replayImpact() }
                    )
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.inkSecondary)
                        Text(tr(findings.cameraMoving ? "video.camera.moving" : "video.camera.fixed"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 13)
                    .frame(height: Self.hudHeight)
                    .nativeLiquidGlass(variant: .regular, in: Capsule())
                }
            }

        case .idle, .failed:
            EmptyView()
        }
    }

    private var trailingCluster: some View {
        HStack(spacing: 0) {
            speedMenu
            clusterDivider
            PlayerIconControl(
                icon: playhead.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                help: tr(playhead.isMuted ? "video.player.unmute" : "video.player.mute"),
                dimmed: playhead.isMuted
            ) {
                model.toggleMute()
            }
            clusterDivider
            PlayerIconControl(
                icon: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                help: tr(isExpanded ? "video.player.collapse" : "video.player.expand")
            ) {
                onToggleExpand()
            }
        }
        .padding(.horizontal, 3)
        .frame(height: Self.hudHeight)
        .nativeLiquidGlass(variant: .regular, in: Capsule())
    }

    private var speedMenu: some View {
        let isCustomRate = abs(playhead.rate - 1.0) > 0.01
        return Menu {
            ForEach(VideoModel.playbackRates, id: \.self) { rate in
                Button {
                    model.setRate(rate)
                } label: {
                    if abs(playhead.rate - rate) < 0.01 {
                        Label(VideoTimecode.rateLabel(rate), systemImage: "checkmark")
                    } else {
                        Text(VideoTimecode.rateLabel(rate))
                    }
                }
            }
        } label: {
            Text(verbatim: VideoTimecode.rateLabel(playhead.rate))
                .font(Theme.Typeface.metric(11, weight: .bold))
                .foregroundStyle(isCustomRate ? Color.black : Color.white.opacity(speedHovering ? 1.0 : 0.90))
                .padding(.horizontal, 9)
                .frame(minWidth: 32)
                .frame(height: 28)
                .background {
                    if isCustomRate {
                        Capsule().fill(Color.white.opacity(0.94))
                    } else if speedHovering {
                        Capsule().fill(Color.white.opacity(0.12))
                    }
                }
                .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { speedHovering = $0 }
        .help(tr("video.player.speed"))
        .accessibilityLabel(tr("video.player.speed"))
        .accessibilityValue(VideoTimecode.rateLabel(playhead.rate))
    }

    private var clusterDivider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(width: 0.75, height: 15)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }

    // MARK: Bottom Liquid Glass Transport Dock

    private var transportDock: some View {
        HStack(spacing: 6) {
            PlayLensButton(isPlaying: playhead.isPlaying) {
                model.togglePlay()
            }

            HStack(spacing: 1) {
                PlayerIconControl(
                    icon: "backward.frame.fill",
                    help: tr("video.player.stepBack"),
                    size: 28,
                    iconSize: 11.5
                ) {
                    model.step(by: -0.25)
                }
                PlayerIconControl(
                    icon: "forward.frame.fill",
                    help: tr("video.player.stepForward"),
                    size: 28,
                    iconSize: 11.5
                ) {
                    model.step(by: 0.25)
                }
            }

            Rectangle()
                .fill(Theme.hairline)
                .frame(width: 0.75, height: 16)
                .padding(.horizontal, 2)
                .accessibilityHidden(true)

            Text(verbatim: VideoTimecode.format(playhead.time))
                .font(Theme.Typeface.metric(11, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(minWidth: 38, alignment: .trailing)
                .accessibilityHidden(true)

            LiquidGlassScrubber(
                time: playhead.time,
                duration: effectiveDuration,
                impactTime: model.findings?.impactTime,
                detectedImpactTime: model.findings?.detectedImpactTime,
                impactMarked: model.findings?.impactMarked ?? false,
                onScrubbingChanged: { scrubbing in
                    isScrubbing = scrubbing
                    if scrubbing { revealChrome() } else { scheduleAutoHide() }
                },
                onSeek: { model.seek(to: $0) }
            )
            .frame(height: 28)

            Text(verbatim: VideoTimecode.format(effectiveDuration))
                .font(Theme.Typeface.metric(11, weight: .medium))
                .foregroundStyle(Theme.inkSecondary)
                .frame(minWidth: 38, alignment: .leading)
                .accessibilityHidden(true)
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .nativeLiquidGlass(variant: .regular, in: Capsule())
        // Time runs left to right universally, matching TimeBar and MotionTimeline.
        .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: Chrome Visibility Helpers

    private func revealChrome() {
        hideTask?.cancel()
        chromeVisible = true
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        guard playhead.isPlaying, !isHovering, !isScrubbing, !reduceMotion else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if playhead.isPlaying && !isHovering && !isScrubbing {
                    chromeVisible = false
                }
            }
        }
    }

    private func triggerFlash(_ icon: String) {
        guard !reduceMotion else { return }
        flashTask?.cancel()
        withAnimation(Theme.quickSpring) { flashIcon = icon }
        flashTask = Task {
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.25)) { flashIcon = nil }
            }
        }
    }
}

// MARK: - Impact Jump Pill

private struct ImpactJumpPill: View {
    let impactTime: Double
    let height: CGFloat
    let isNearImpact: Bool
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6.5) {
                ZStack {
                    Circle()
                        .fill(Theme.red.opacity(isNearImpact ? 0.45 : 0.22))
                        .frame(width: isNearImpact ? 14 : 11, height: isNearImpact ? 14 : 11)
                    Circle()
                        .fill(Theme.red)
                        .frame(width: 6.5, height: 6.5)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isNearImpact)

                Text(String(format: tr("video.impact.at"), MotionTimeline.clock(impactTime)))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)

                Image(systemName: "gobackward")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(hovering ? Theme.ink : Theme.inkSecondary)
            }
            .padding(.horizontal, 13)
            .frame(height: height)
            .nativeLiquidGlass(variant: .regular, interactive: true, in: Capsule())
            .overlay {
                Capsule()
                    .fill(Color.white.opacity(hovering ? 0.08 : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(hovering && !reduceMotion ? 1.02 : 1.0)
            .animation(reduceMotion ? nil : Theme.quickSpring, value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(tr("video.replay"))
        .accessibilityLabel(tr("video.replay"))
        .accessibilityValue(MotionTimeline.clock(impactTime))
    }
}

// MARK: - Transport Buttons

/// Solid white primary playback lens matching `PrimaryButtonStyle` and `TimeBar`.
private struct PlayLensButton: View {
    let isPlaying: Bool
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.black)
                .offset(x: isPlaying ? 0 : 1)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(Color.white.opacity(hovering ? 1.0 : 0.94))
                        .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
                )
                .contentShape(Circle())
                .scaleEffect(hovering && !reduceMotion ? 1.05 : 1.0)
                .animation(reduceMotion ? nil : Theme.quickSpring, value: hovering)
        }
        .buttonStyle(SidebarTabButtonStyle())
        .onHover { hovering = $0 }
        .help(tr(isPlaying ? "video.player.pause" : "video.player.play"))
        .accessibilityLabel(tr(isPlaying ? "video.player.pause" : "video.player.play"))
    }
}

/// Compact circular button for inside a floating Liquid Glass capsule group.
private struct PlayerIconControl: View {
    let icon: String
    let help: String
    var size: CGFloat = 28
    var iconSize: CGFloat = 12
    var dimmed = false
    var accentDot: Color? = nil
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(Color.white.opacity(hovering ? 1.0 : (dimmed ? 0.56 : 0.88)))
                .overlay(alignment: .topTrailing) {
                    if let accentDot {
                        Circle()
                            .fill(accentDot)
                            .frame(width: 5, height: 5)
                            .offset(x: 3, y: -2.5)
                    }
                }
                .frame(width: size, height: size)
                .background(
                    Circle().fill(Color.white.opacity(hovering ? 0.12 : 0))
                )
                .contentShape(Circle())
        }
        .buttonStyle(SidebarTabButtonStyle())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Interactive Liquid Glass Scrubber

/// Precision video scrubber with a glowing red impact marker, hover time preview,
/// and a tactile thumb that expands into a clear Liquid Glass lens while dragging.
private struct LiquidGlassScrubber: View {
    let time: Double
    let duration: Double
    let impactTime: Double?
    let detectedImpactTime: Double?
    let impactMarked: Bool
    let onScrubbingChanged: (Bool) -> Void
    let onSeek: (Double) -> Void

    @State private var dragging = false
    @State private var hovering = false
    @State private var hoverTime: Double?
    @State private var lastSnappedImpact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let horizontalInset: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let span = max(duration, 0.1)
            let trackWidth = max(geo.size.width - Self.horizontalInset * 2, 1)
            let fraction = min(max(time / span, 0), 1)
            let trackH: CGFloat = (dragging || hovering) ? 6 : 4.5
            let centerY = geo.size.height / 2
            let xFor = { (t: Double) -> CGFloat in
                Self.horizontalInset + CGFloat(min(max(t / span, 0), 1)) * trackWidth
            }
            let timeAt = { (px: CGFloat) -> Double in
                let f = min(max((px - Self.horizontalInset) / trackWidth, 0), 1)
                return Double(f) * span
            }
            let thumbX = Self.horizontalInset + CGFloat(fraction) * trackWidth

            ZStack(alignment: .leading) {
                // Base track
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: trackWidth, height: trackH)
                    .offset(x: Self.horizontalInset)

                // Hover preview fill
                if let hoverTime, hovering, !dragging {
                    let hoverW = max(trackH, CGFloat(min(max(hoverTime / span, 0), 1)) * trackWidth)
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: hoverW, height: trackH)
                        .offset(x: Self.horizontalInset)
                }

                // Elapsed progress fill
                Capsule()
                    .fill(Color.white.opacity(0.94))
                    .frame(width: max(trackH, CGFloat(fraction) * trackWidth), height: trackH)
                    .offset(x: Self.horizontalInset)

                // Detector's original guess when the impact was manually reviewed
                if impactMarked, let guess = detectedImpactTime,
                   abs(guess - (impactTime ?? guess)) > 0.2 {
                    Capsule()
                        .fill(Color.white.opacity(0.42))
                        .frame(width: 2, height: 10)
                        .position(x: xFor(guess), y: centerY)
                }

                // Impact beacon right on the video scrubber
                if let impactTime {
                    let ix = xFor(impactTime)
                    Circle()
                        .fill(Theme.red.opacity(0.38))
                        .frame(width: 14, height: 14)
                        .position(x: ix, y: centerY)
                    Circle()
                        .fill(Theme.red)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.2))
                        .frame(width: 7.5, height: 7.5)
                        .position(x: ix, y: centerY)
                }

                // Scrubber thumb: crisp white dot at rest, luminous clear Liquid Glass lens while dragging
                scrubberThumb
                    .position(x: thumbX, y: centerY)

                // Hover timecode preview pill
                if let previewTime = dragging ? time : hoverTime, (hovering || dragging) {
                    let px = min(max(xFor(previewTime), 28), geo.size.width - 28)
                    let isNearImpact = impactTime.map { abs(previewTime - $0) < 0.3 } ?? false
                    HStack(spacing: 4) {
                        if isNearImpact {
                            Circle().fill(Theme.red).frame(width: 5, height: 5)
                        }
                        Text(verbatim: VideoTimecode.format(previewTime))
                            .font(Theme.Typeface.metric(10, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
                    .position(x: px, y: -12)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    hovering = true
                    hoverTime = timeAt(loc.x)
                case .ended:
                    hovering = false
                    hoverTime = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !dragging {
                            dragging = true
                            onScrubbingChanged(true)
                        }
                        let target = timeAt(value.location.x)
                        if let impactTime {
                            let near = abs(target - impactTime) < 0.16
                            if near && !lastSnappedImpact {
                                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                            }
                            lastSnappedImpact = near
                        }
                        onSeek(target)
                    }
                    .onEnded { _ in
                        dragging = false
                        lastSnappedImpact = false
                        onScrubbingChanged(false)
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
        }
        .accessibilityElement()
        .accessibilityLabel(tr("video.player.scrubber"))
        .accessibilityValue(VideoTimecode.format(time))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(min(duration, time + 0.5))
            case .decrement: onSeek(max(0, time - 0.5))
            @unknown default: break
            }
        }
    }

    @ViewBuilder
    private var scrubberThumb: some View {
        let size = dragging ? CGSize(width: 26, height: 16) : (hovering ? CGSize(width: 13, height: 13) : CGSize(width: 11, height: 11))
        ZStack {
            if dragging {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                    .nativeLiquidGlass(variant: .clear, tint: .white.opacity(0.22), interactive: true, in: Capsule())
            } else {
                Capsule()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: dragging)
        .allowsHitTesting(false)
    }
}

// MARK: - Expanded Liquid Glass Cinema Overlay

/// Full-window Liquid Glass cinema sheet for close inspection of crash frames,
/// sharing the same `AVPlayer`, synchronized timeline, and key frames without restarting playback.
struct VideoExpandedOverlay: View {
    @ObservedObject var model: VideoModel
    let clip: VideoModel.Clip
    let dismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black.opacity(0.86)
                .ignoresSafeArea()
                .background(.ultraThinMaterial)
                .onTapGesture { dismiss() }

            VStack(spacing: 14) {
                // Header bar
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(clip.title)
                            .font(Theme.Typeface.title)
                            .latinTracking(-0.2)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        if let note = clip.example?.sourceNote {
                            Text(note)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.inkSecondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 12)
                    GlassIconButton(
                        icon: "xmark",
                        help: tr("video.player.collapse"),
                        size: 34,
                        action: dismiss
                    )
                    .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 6)

                // Main cinema glass shell
                GlassCard(padding: 14, radius: Theme.Radius.hero, variant: .regular) {
                    VStack(spacing: 12) {
                        VideoPlayerStage(
                            model: model,
                            playhead: model.playhead,
                            isExpanded: true,
                            cornerRadius: 18,
                            onToggleExpand: dismiss
                        )
                        .frame(maxHeight: 540)

                        if model.phase == .done, let findings = model.findings {
                            HStack(alignment: .center, spacing: 14) {
                                MotionTimeline(findings: findings, playhead: model.playhead, height: 64) {
                                    model.seek(to: $0)
                                }
                                .frame(maxWidth: .infinity)

                                if !model.keyFrames.isEmpty {
                                    KeyFrameStrip(
                                        frames: model.keyFrames,
                                        playhead: model.playhead,
                                        compact: true
                                    ) { model.seek(to: $0) }
                                    .frame(width: 340)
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
                        }
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 42)
            .padding(.bottom, 28)
            .frame(maxWidth: 1120)
        }
        .focusable()
        .onKeyPress(.space) {
            model.togglePlay()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            model.step(by: -0.25)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            model.step(by: 0.25)
            return .handled
        }
        .onKeyPress("r") {
            model.replayImpact()
            return .handled
        }
        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.97)))
    }
}
