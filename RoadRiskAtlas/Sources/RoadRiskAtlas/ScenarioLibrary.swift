import SwiftUI

// MARK: - Scenario list

/// The ready-made scenarios as a full-height Liquid Glass inspector. Each group sits in an inset
/// tray with hairlines, one white lens glides to the chosen row (as in the sidebar), and every row
/// carries its own serious-or-fatal figure in the result gauge's colours.
struct ScenarioLibrary: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: PredictorModel
    @ObservedObject var risks: ScenarioRiskModel
    @Namespace private var selectionSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 372

    /// "SUV · 65 mph · 02:00". Figures are isolated, and Arabic gets a leading right-to-left mark,
    /// so the parts keep reading order even when the first one is Latin (SUV).
    static func detail(_ preset: PredictorModel.Preset) -> String {
        let user = PredictorModel.resolvedValues(preset)["road_user"] ?? "car"
        let parts = [shortRoadUser(user), ltrIsolated("\(preset.speed) mph"), ltrIsolated(ScenarioBrief.clock(preset.hour))]
        return (AppLanguage.current == .ar ? "\u{200F}" : "") + parts.joined(separator: " · ")
    }

    /// One or two words ("Pickup"), since the row title already says what happened.
    static func shortRoadUser(_ code: String) -> String {
        let key = "scenario.user." + code
        let label = tr(key)
        return label == key ? FeatureLabels.option("road_user", code: code) : label
    }

    var body: some View {
        let activeID = model.activePreset?.id
        let base = Baselines(meta: app.engine.meta)

        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("predict.scenarios"))
                    .font(Theme.Typeface.title)
                    .latinTracking(-0.2)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(tr("predict.scenarios.subtitle"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(PredictorModel.PresetGroup.allCases) { group in
                            ScenarioGroup(group: group, activeID: activeID, risks: risks.severe, base: base,
                                          selectionSpace: selectionSpace) { model.apply($0) }
                        }
                    }
                    // Room for the edge fades, so the first and last rows start fully visible.
                    .padding(.vertical, 10)
                    .animation(reduceMotion ? nil : Theme.fluidSpring, value: activeID)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: risks.severe.isEmpty)
                }
                .scrollIndicators(.never)
                .mask(edgeFade)
                // Only on arrival: a row the user clicks is already in view, so never jump then.
                .onAppear {
                    if let activeID { proxy.scrollTo(activeID, anchor: .center) }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 18)
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .nativeLiquidGlass(variant: .regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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

/// One group: a quiet label with its count, then the rows in a flat inset tray.
private struct ScenarioGroup: View {
    let group: PredictorModel.PresetGroup
    let activeID: String?
    let risks: [String: Double]
    let base: Baselines
    let selectionSpace: Namespace.ID
    let choose: (PredictorModel.Preset) -> Void

    static let trayRadius: CGFloat = 18
    static let trayInset: CGFloat = 4

    var body: some View {
        let presets = PredictorModel.presets(in: group)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: group.icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.inkTertiary)
                    .accessibilityHidden(true)
                Text(group.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                Text("\(presets.count)")
                    .font(Theme.Typeface.metric(11, weight: .medium))
                    .foregroundStyle(Theme.inkTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)

            VStack(spacing: 0) {
                ForEach(Array(presets.enumerated()), id: \.element.id) { index, preset in
                    if index > 0 {
                        // No hairline touches the lens, as in Apple's grouped lists.
                        let touchesLens = preset.id == activeID || presets[index - 1].id == activeID
                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(height: 0.75)
                            .padding(.leading, ScenarioRow.textInset)
                            .padding(.trailing, 10)
                            .opacity(touchesLens ? 0 : 1)
                            .accessibilityHidden(true)
                    }
                    let risk = risks[preset.id]
                    ScenarioRow(preset: preset, selected: preset.id == activeID, risk: risk,
                                riskColor: risk.map { RiskLevel(ratio: $0 / max(base.severe, 1e-9)).color } ?? .clear,
                                selectionSpace: selectionSpace) { choose(preset) }
                        .id(preset.id)
                }
            }
            .padding(Self.trayInset)
            .background(
                RoundedRectangle(cornerRadius: Self.trayRadius, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
        }
    }
}

private struct ScenarioRow: View {
    let preset: PredictorModel.Preset
    let selected: Bool
    let risk: Double?
    let riskColor: Color
    let selectionSpace: Namespace.ID
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let padding: CGFloat = 8
    static let tile: CGFloat = 30
    static let spacing: CGFloat = 11
    /// Hairlines start at the row titles.
    static var textInset: CGFloat { ScenarioGroup.trayInset + padding + tile + spacing }

    var body: some View {
        // Concentric with the tray: its radius minus the inset.
        let shape = RoundedRectangle(cornerRadius: ScenarioGroup.trayRadius - ScenarioGroup.trayInset, style: .continuous)
        let detail = ScenarioLibrary.detail(preset)

        Button(action: action) {
            HStack(spacing: Self.spacing) {
                GlyphTile(icon: preset.icon, size: Self.tile, inverted: selected, highlighted: hovering, circular: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(Theme.Typeface.metric(11, weight: .medium))
                        .foregroundStyle(selected ? Color.black.opacity(0.5) : Theme.inkTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                RiskMeter(value: risk, color: riskColor, onLens: selected)
            }
            .foregroundStyle(selected ? Color.black : Theme.ink)
            .padding(.horizontal, Self.padding)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if selected {
                    shape.fill(Color.white.opacity(0.94))
                        .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
                        .matchedGeometryEffect(id: "scenario.selection", in: selectionSpace)
                } else if hovering {
                    shape.fill(Color.white.opacity(0.06))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(ScenarioRowButtonStyle())
        .onHover { isHovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hovering = isHovering }
        }
        .accessibilityLabel(preset.title)
        .accessibilityValue(risk.map { detail + ", " + String(format: tr("scenario.riskA11y"), RiskMeter.figure($0)) } ?? detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A slight press-in, like the sidebar rows.
private struct ScenarioRowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : Theme.quickSpring, value: configuration.isPressed)
    }
}

/// A scenario's serious-or-fatal probability: the figure over a short bar coloured like the
/// result gauge. Stacked rows line the bars up into one column, so scenarios compare at a glance.
/// Until the figure arrives only the empty track shows, so rows never change size.
struct RiskMeter: View {
    let value: Double?
    let color: Color
    var onLens = false

    static let barWidth: CGFloat = 38

    static func figure(_ value: Double) -> String {
        Fmt.number(value * 100, digits: value < 0.1 ? 1 : 0) + "%"
    }

    var body: some View {
        // Probabilities run 0–100 % on a linear bar; a sliver always shows the colour.
        let fill = max(4, Self.barWidth * min(1, value ?? 0))

        VStack(alignment: .trailing, spacing: 5) {
            Text(value.map(Self.figure) ?? " ")
                .font(Theme.Typeface.metric(12, weight: .semibold))
                .foregroundStyle(onLens ? Color.black.opacity(0.82) : Theme.ink.opacity(0.92))
            // A magnitude bar: it fills from the leading edge, so it mirrors in Arabic.
            ZStack(alignment: .leading) {
                Capsule().fill(onLens ? Color.black.opacity(0.1) : Color.white.opacity(0.1))
                if value != nil {
                    Capsule().fill(color).frame(width: fill)
                        .transition(.opacity)
                }
            }
            .frame(width: Self.barWidth, height: 4)
        }
        .frame(minWidth: Self.barWidth, alignment: .trailing)
        .accessibilityHidden(true)
    }
}

// MARK: - Chosen scenario

/// The chosen scenario under the screen title: its name and the facts that define it, so the
/// result always says what it was computed for.
struct ScenarioBrief: View {
    @ObservedObject var model: PredictorModel

    struct Fact: Identifiable {
        let id: String
        let icon: String
        let text: String
    }

    static func clock(_ hour: Int) -> String { String(format: "%02d:00", hour) }

    var body: some View {
        if let preset = model.activePreset {
            VStack(alignment: .leading, spacing: Theme.Spacing.header) {
                SectionHeader(title: preset.title, subtitle: preset.group.title)
                FlowLayout(spacing: 7) {
                    ForEach(Self.facts(values: model.values, speed: model.speed, hour: model.hour)) { fact in
                        PredictPill(text: fact.text, icon: fact.icon)
                    }
                }
                .padding(.horizontal, Theme.Spacing.headerInset)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Who, how they were protected, the crash, the road and the conditions. Clear, dry weather
    /// and "not applicable" protection are left out: they describe nothing.
    static func facts(values: [String: String], speed: Int, hour: Int) -> [Fact] {
        func option(_ feature: String) -> String { FeatureLabels.option(feature, code: values[feature] ?? "unknown") }
        func fact(_ feature: String, icon: String? = nil, unless skipped: Set<String> = []) -> Fact? {
            guard let code = values[feature], !skipped.contains(code) else { return nil }
            return Fact(id: feature, icon: icon ?? FeatureLabels.icon(feature), text: option(feature))
        }
        let user = values["road_user"] ?? "car"
        let light = values["light"] ?? "daylight"
        let person = [option("person_role"), option("age_group"), option("sex")].joined(separator: " · ")
        let candidates: [Fact?] = [
            Fact(id: "road_user", icon: roadUserIcon(user), text: option("road_user")),
            Fact(id: "person", icon: "person.fill", text: person),
            fact("protection", unless: ["not_applicable"]),
            fact("ejection", unless: ["not_ejected", "not_applicable"]),
            fact("collision_type"),
            Fact(id: "speed_limit", icon: "speedometer", text: "\(speed) mph"),
            fact("urbanicity", icon: values["urbanicity"] == "rural" ? "tree.fill" : "building.2.fill"),
            Fact(id: "hour", icon: "clock", text: clock(hour)),
            fact("light", icon: lightIcon(light)),
            fact("weather", unless: ["clear"]),
            fact("surface", unless: ["dry"]),
        ]
        return candidates.compactMap { $0 }
    }

    private static func roadUserIcon(_ code: String) -> String {
        switch code {
        case "pedestrian": return "figure.walk"
        case "cyclist": return "bicycle"
        case "motorcycle": return "motorcycle"
        case "bus": return "bus.fill"
        case "large_truck": return "truck.box.fill"
        default: return "car.fill"
        }
    }

    private static func lightIcon(_ code: String) -> String {
        switch code {
        case "daylight": return "sun.max.fill"
        case "dawn_dusk": return "sunset.fill"
        default: return "moon.fill"
        }
    }
}
