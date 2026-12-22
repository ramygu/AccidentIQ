import SwiftUI

/// The crash as the model sees it, in one compact grid: every cell is a menu that corrects its
/// value. Guesses nobody needs to see wait behind "All Details".
struct VideoReadings: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: VideoModel
    let findings: VideoFindings
    @State private var showsAll = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let crash = ["collision_type", "road_user", "counterpart", "impact_point", "vehicles_involved", "speed_limit",
                        "light", "hour", "day_of_week", "weather", "surface", "urbanicity", "junction", "trafficway",
                        "alignment", "rollover", "region", "vehicle_age"]
    static let person = ["person_role", "age_group", "protection", "sex", "airbag", "ejection"]
    /// Always shown, even when assumed: they move the answer most, so they are worth checking.
    private static let essential: Set<String> = ["collision_type", "road_user", "counterpart", "speed_limit",
                                                 "person_role", "age_group", "protection"]
    /// Readings from the picture below this are guesses, shown only with everything else.
    static let shownConfidence = 0.5

    static func isShown(_ feature: String, origin: InputOrigin, roadUser: String) -> Bool {
        guard isChoice(feature, roadUser: roadUser) else { return false }
        if essential.contains(feature) { return true }
        switch origin {
        case .video(let confidence, _): return confidence >= shownConfidence
        case .assumed: return false
        case .source, .reviewed, .user: return true
        }
    }

    /// A pedestrian has no seat, belt or airbag to choose.
    static func isChoice(_ feature: String, roadUser: String) -> Bool {
        (PredictorModel.allowed(feature, roadUser: roadUser)?.count ?? 2) > 1
    }

    var body: some View {
        GlassSection(title: tr("video.read.title"), subtitle: tr("video.read.subtitle")) {
            HStack(spacing: 8) {
                if model.hasOverrides {
                    Button(tr("video.reset")) { model.clearOverrides() }
                }
                Button(tr(showsAll ? "video.read.fewer" : "video.read.all")) {
                    withAnimation(reduceMotion ? nil : ResultMotion.value) { showsAll.toggle() }
                }
            }
            .nativeGlassButton()
            .controlSize(.small)
        } content: {
            VStack(alignment: .leading, spacing: 18) {
                group(title: nil, features: Self.crash)
                group(title: tr("video.person.title"), features: Self.person)
            }
        }
    }

    @ViewBuilder
    private func group(title: String?, features: [String]) -> some View {
        let roadUser = model.values["road_user"] ?? "car"
        let shown = features.filter {
            showsAll ? Self.isChoice($0, roadUser: roadUser)
                : Self.isShown($0, origin: model.origins[$0] ?? .assumed, roadUser: roadUser)
        }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                if let title { SectionLabel(text: title) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 8, alignment: .leading)], spacing: 8) {
                    ForEach(shown, id: \.self) { ReadingCell(feature: $0, model: model) }
                }
            }
        }
    }
}

/// One value: what it is above, its value below. The whole cell opens the menu.
struct ReadingCell: View {
    @EnvironmentObject var app: AppState
    let feature: String
    @ObservedObject var model: VideoModel
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let origin = model.origins[feature] ?? .assumed
        let code = model.values[feature] ?? model.numbers[feature].map(String.init) ?? "unknown"
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.inner - 2, style: .continuous)

        Menu {
            ForEach(model.options(for: feature, meta: app.engine.meta), id: \.self) { option in
                Button(Self.label(feature, code: option)) { model.set(feature, to: option) }
            }
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(FeatureLabels.title(feature))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.inkTertiary)
                    Text(Self.label(feature, code: code))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(origin == .assumed ? Theme.inkTertiary : Theme.ink)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(hovering ? Theme.inkSecondary : Theme.inkQuaternary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color.white.opacity(hovering ? 0.10 : 0.055)))
            .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { isHovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hovering = isHovering }
        }
        .help(Self.evidence(origin))
        .accessibilityLabel(FeatureLabels.title(feature))
        .accessibilityValue(Self.label(feature, code: code))
    }

    static func label(_ feature: String, code: String) -> String {
        switch feature {
        case "speed_limit": return ltrIsolated("\(code) mph")
        case "hour": return ltrIsolated(ScenarioBrief.clock(Int(code) ?? 0))
        case "vehicle_age": return years(Int(code) ?? 0)
        default: return FeatureLabels.option(feature, code: code)
        }
    }

    /// "8 years" / «8 سنوات»: Arabic counts take سنوات from 3 to 10 and سنة otherwise.
    static func years(_ n: Int) -> String {
        let number = ltrIsolated("\(n)")
        guard AppLanguage.current == .ar else { return n == 1 ? "1 year" : "\(n) years" }
        switch n {
        case 0: return "أقل من سنة"
        case 1: return "سنة واحدة"
        case 2: return "سنتان"
        case 3...10: return "\(number) سنوات"
        default: return "\(number) سنة"
        }
    }

    /// Where the value came from, on hover.
    static func evidence(_ origin: InputOrigin) -> String {
        switch origin {
        case .video(let confidence, let evidence):
            return tr("origin.video") + " · " + ltrIsolated("\(Int((confidence * 100).rounded()))%") + "\n" + tr(evidence)
        case .source: return tr("origin.source.detail")
        case .reviewed: return tr("origin.reviewed.detail")
        case .user: return tr("origin.user.detail")
        case .assumed: return tr("origin.assumed.detail")
        }
    }
}
