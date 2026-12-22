import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The trailing inspector of the video screen: the bundled clips in groups, each with a still and
/// the model's chance of a serious or fatal injury, and the button that adds the user's own clip.
/// It is the same list as Predict's scenarios: inset trays, hairlines, one white lens that glides.
struct VideoLibrary: View {
    @ObservedObject var model: VideoModel
    let base: Baselines
    @ObservedObject private var thumbnails = ClipThumbnails.shared
    @Namespace private var selectionSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let trayRadius: CGFloat = 18
    private static let trayInset: CGFloat = 4

    var body: some View {
        let selectedID = model.clip?.example?.id

        VStack(alignment: .leading, spacing: 10) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if case .file(let url) = model.clip { ownClip(url) }
                        ForEach(VideoExample.Group.allCases) { group in
                            section(group, selectedID: selectedID)
                        }
                        if let example = model.clip?.example { SourceBlock(example: example) }
                    }
                    // Room for the edge fades, so the first and last rows start fully visible.
                    .padding(.vertical, 10)
                    .animation(reduceMotion ? nil : Theme.fluidSpring, value: selectedID)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: model.scores.isEmpty)
                }
                .scrollIndicators(.never)
                .mask(edgeFade)
                // Only on arrival: a row the user clicks is already in view, so never jump then.
                .onAppear {
                    if let selectedID { proxy.scrollTo(selectedID, anchor: .center) }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 18)
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .nativeLiquidGlass(variant: .regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("video.examples"))
                    .font(Theme.Typeface.title)
                    .latinTracking(-0.2)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(tr("video.examples.subtitle"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: chooseFile) {
                Label(tr("video.add"), systemImage: "plus")
            }
            .nativeGlassButton(prominent: true)
            .controlSize(.small)
            .fixedSize()
            .help(tr("video.add.help"))
        }
        .padding(.leading, 6)
    }

    private func ownClip(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            GroupHeader(title: tr("video.yours"), icon: "film", count: nil)
            tray {
                ClipRow(title: url.deletingPathExtension().lastPathComponent, icon: "film",
                        still: model.playhead.posterFrame,
                        seconds: model.findings?.duration,
                        risk: model.result?.severeProbability, base: base,
                        selected: true, selectionSpace: selectionSpace) {}
            }
        }
    }

    @ViewBuilder
    private func section(_ group: VideoExample.Group, selectedID: String?) -> some View {
        let examples = VideoExample.all.filter { $0.group == group }
        if !examples.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                GroupHeader(title: group.title, icon: group.icon, count: examples.count)
                tray {
                    ForEach(Array(examples.enumerated()), id: \.element.id) { index, example in
                        if index > 0 {
                            // No hairline touches the lens, as in Apple's grouped lists.
                            hairline(hidden: example.id == selectedID || examples[index - 1].id == selectedID)
                        }
                        ClipRow(title: example.title, icon: example.icon,
                                still: thumbnails.image(for: example), seconds: example.seconds,
                                outcome: example.reportedHarm, detail: Self.detail(example),
                                risk: model.scores[example.id], base: base,
                                selected: example.id == selectedID, selectionSpace: selectionSpace) {
                            model.open(example)
                        }
                        .id(example.id)
                    }
                }
            }
        }
    }

    private func tray<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .padding(Self.trayInset)
            .background(RoundedRectangle(cornerRadius: Self.trayRadius, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func hairline(hidden: Bool) -> some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 0.75)
            .padding(.leading, ClipRow.textInset)
            .padding(.trailing, 10)
            .opacity(hidden ? 0 : 1)
            .accessibilityHidden(true)
    }

    /// "Los Angeles · Jul 2024". Clips with a reported injury show that first, then the date.
    static func detail(_ example: VideoExample) -> String {
        let parts = [example.reportedHarm == nil ? example.place : nil, example.filmedText].compactMap { $0 }
        return (AppLanguage.current == .ar ? "\u{200F}" : "") + parts.joined(separator: " · ")
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = tr("video.add.panel")
        if panel.runModal() == .OK, let url = panel.url { model.open(file: url) }
    }

    /// Rows dissolve under the header and the lens's lower rim instead of being cut off.
    private var edgeFade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 12)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 26)
        }
    }
}

private struct GroupHeader: View {
    let title: String
    let icon: String
    let count: Int?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.inkTertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if let count {
                Text("\(count)")
                    .font(Theme.Typeface.metric(11, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
    }
}

/// One clip: a still with its length, the title, where it was filmed or what was reported, and
/// the model's chance of a serious or fatal injury.
private struct ClipRow: View {
    let title: String
    let icon: String
    let still: CGImage?
    let seconds: Double?
    var outcome: VideoExample.Outcome? = nil
    var detail: String? = nil
    let risk: Double?
    let base: Baselines
    let selected: Bool
    let selectionSpace: Namespace.ID
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let still = CGSize(width: 92, height: 52)
    static let padding: CGFloat = 7
    static let spacing: CGFloat = 11
    static let radius: CGFloat = 14
    /// Hairlines start at the row titles.
    static var textInset: CGFloat { padding + still.width + spacing }

    private var length: String? {
        seconds.map { String(format: tr("video.seconds"), ltrIsolated(String(format: "%.0f", $0))) }
    }

    var body: some View {
        // Concentric with the tray: its radius minus the inset.
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)

        Button(action: action) {
            HStack(spacing: Self.spacing) {
                picture
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    detailLine
                }
                Spacer(minLength: 2)
                RiskMeter(value: risk, color: risk.map { RiskLevel(ratio: $0 / max(base.severe, 1e-9)).color } ?? .clear,
                          onLens: selected)
            }
            .foregroundStyle(selected ? Color.black : Theme.ink)
            .padding(Self.padding)
            .padding(.trailing, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if selected {
                    shape.fill(Color.white.opacity(0.94))
                        .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
                        .matchedGeometryEffect(id: "video.selection", in: selectionSpace)
                } else if hovering {
                    shape.fill(Color.white.opacity(0.06))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(ClipRowButtonStyle())
        .onHover { isHovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hovering = isHovering }
        }
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var detailLine: some View {
        HStack(spacing: 5) {
            if let outcome {
                Circle().fill(outcome.color).frame(width: 6, height: 6)
                Text(outcome.title)
                    .foregroundStyle(selected ? Color.black.opacity(0.72) : Theme.ink.opacity(0.86))
            }
            if let detail, !detail.isEmpty {
                if outcome != nil { Text(verbatim: "·").foregroundStyle(selected ? Color.black.opacity(0.4) : Theme.inkQuaternary) }
                Text(verbatim: detail)
                    .foregroundStyle(selected ? Color.black.opacity(0.5) : Theme.inkTertiary)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
    }

    private var picture: some View {
        // Concentric with the row's lens: its radius minus the padding, a little rounder to read as a still.
        let shape = RoundedRectangle(cornerRadius: Self.radius - Self.padding + 1.5, style: .continuous)
        return Color.white.opacity(0.08)
            .frame(width: Self.still.width, height: Self.still.height)
            .overlay {
                if let still {
                    Image(decorative: still, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? Color.black.opacity(0.6) : Theme.inkSecondary)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let length {
                    Text(verbatim: length)
                        .font(Theme.Typeface.metric(9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.black.opacity(0.62)))
                        .padding(4)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(selected ? Color.black.opacity(0.12) : Color.white.opacity(0.12), lineWidth: 0.75))
            .accessibilityHidden(true)
    }

    private var accessibilityValue: String {
        [outcome?.title, detail, length,
         risk.map { String(format: tr("scenario.riskA11y"), RiskMeter.figure($0)) }]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// A slight press-in, like the sidebar rows.
private struct ClipRowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : Theme.quickSpring, value: configuration.isPressed)
    }
}

extension VideoExample {
    /// A reported death or severe injury, named on the clip's row.
    var reportedHarm: Outcome? { outcome.flatMap { $0.isHarm ? $0 : nil } }
}

extension VideoExample.Outcome {
    var title: String { tr("video.outcome.\(rawValue)") }
    var color: Color {
        switch self {
        case .fatal: return Theme.red
        case .severe: return Theme.amber
        case .unhurt: return Theme.green
        }
    }
}

/// Who filmed the chosen clip; the row opens its source page, and its licence shows on hover.
private struct SourceBlock: View {
    let example: VideoExample

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            GroupHeader(title: tr("video.sources.title"), icon: "link", count: nil)
            Link(destination: example.page) {
                HStack(alignment: .top, spacing: 8) {
                    Text(example.credit)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.ink.opacity(0.86))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.inkSecondary)
                        .padding(.top, 1)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(shape.fill(Color.white.opacity(0.05)))
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .help(example.licence)
        }
    }
}
