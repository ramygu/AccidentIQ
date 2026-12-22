import AVFoundation
import SwiftUI

/// A still of each bundled clip, for the library rows.
@MainActor
final class ClipThumbnails: ObservableObject {
    static let shared = ClipThumbnails()

    @Published private(set) var images: [String: CGImage] = [:]
    private var loading: Set<String> = []

    func image(for example: VideoExample) -> CGImage? {
        if let image = images[example.id] { return image }
        load(example)
        return nil
    }

    private func load(_ example: VideoExample) {
        guard !loading.contains(example.id), let url = example.url else { return }
        loading.insert(example.id)
        // Early in the clip, before anyone is struck.
        let time = min(1.0, example.seconds / 3)
        Task { [weak self] in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 360, height: 360)
            let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            guard let self else { return }
            self.loading.remove(example.id)
            if let image { self.images[example.id] = image }
        }
    }
}

/// Three stills, a second before the impact, at it and a second after; a click seeks there.
/// Time runs left to right in both languages, as on the timeline above.
struct KeyFrameStrip: View {
    let frames: [KeyFrame]
    @ObservedObject var playhead: Playhead
    var compact = false
    let seek: (Double) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: compact ? 8 : 10) {
            ForEach(frames) { frame in
                KeyFrameTile(
                    frame: frame,
                    isActive: abs(playhead.time - frame.time) < 0.45,
                    compact: compact
                ) { seek(frame.time) }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("video.frames"))
    }
}

private struct KeyFrameTile: View {
    let frame: KeyFrame
    let isActive: Bool
    let compact: Bool
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isImpact: Bool { frame.moment == .impact }

    private var borderColor: Color {
        if isImpact { return Theme.red.opacity(isActive || hovering ? 1.0 : 0.82) }
        if isActive { return Color.white.opacity(0.85) }
        if hovering { return Color.white.opacity(0.45) }
        return Theme.hairline
    }

    private var borderWidth: CGFloat {
        if isImpact { return isActive ? 2.0 : 1.5 }
        return isActive ? 1.5 : 0.8
    }

    var body: some View {
        let radius: CGFloat = compact ? 10 : 13
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let pillAlignment: Alignment = AppLanguage.current == .ar ? .bottomTrailing : .bottomLeading

        Button(action: action) {
            ZStack(alignment: pillAlignment) {
                Color.black
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        Image(decorative: frame.image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                    .overlay {
                        LinearGradient(
                            colors: [.clear, .clear, Color.black.opacity(0.72)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .overlay {
                        shape.fill(Color.white.opacity(hovering ? 0.08 : 0))
                    }

                // Frosted timecode & moment pill overlaid neatly at the bottom edge
                HStack(spacing: 5) {
                    if isImpact {
                        Circle()
                            .fill(Theme.red)
                            .frame(width: 5.5, height: 5.5)
                    }
                    if !compact {
                        Text(tr("video.frame.\(frame.moment.rawValue)"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(isImpact ? .white : Color.white.opacity(0.90))
                    }
                    Text(verbatim: MotionTimeline.clock(frame.time))
                        .font(Theme.Typeface.metric(10, weight: .semibold))
                        .foregroundStyle(compact && isImpact ? .white : Theme.inkSecondary)
                }
                .environment(\.layoutDirection, AppLanguage.current == .ar ? .rightToLeft : .leftToRight)
                .lineLimit(1)
                .padding(.horizontal, compact ? 7 : 8.5)
                .padding(.vertical, compact ? 3 : 4)
                .background {
                    Capsule()
                        .fill(Color.black.opacity(0.56))
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isImpact ? Theme.red.opacity(0.45) : Color.white.opacity(0.16),
                            lineWidth: 0.6
                        )
                )
                .padding(compact ? 5 : 7)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(borderColor, lineWidth: borderWidth))
            .shadow(
                color: isImpact ? Theme.red.opacity(isActive ? 0.28 : 0.12) : .black.opacity(hovering ? 0.35 : 0.18),
                radius: hovering || isActive ? 8 : 4,
                y: 2
            )
            .scaleEffect(hovering && !reduceMotion ? 1.015 : 1.0)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .onHover { isHovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hovering = isHovering }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isActive)
        .accessibilityLabel(tr("video.frame.\(frame.moment.rawValue)"))
        .accessibilityValue(MotionTimeline.clock(frame.time))
    }
}
