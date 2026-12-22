import SwiftUI
import Charts
import AppKit

// MARK: - View model

@MainActor
protocol PredictionServing: AnyObject {
    var isReady: Bool { get }
    func predict(_ inputs: [String: Any]) async throws -> Prediction
    func profile(_ inputs: [String: Any], vary: String) async throws -> [ProfilePoint]
}

extension MLEngine: PredictionServing {}

@MainActor
final class PredictorModel: ObservableObject {
    /// The sidecar's default scenario (features.DEFAULT_SCENARIO): a belted car driver in an
    /// urban angle crash on a dry afternoon.
    static let defaults: [String: String] = [
        "region": "south", "urbanicity": "urban", "day_of_week": "4", "light": "daylight",
        "weather": "clear", "surface": "dry", "alignment": "straight", "junction": "intersection",
        "trafficway": "undivided", "road_user": "car", "counterpart": "car", "collision_type": "angle",
        "impact_point": "front", "rollover": "no", "vehicles_involved": "2", "person_role": "driver",
        "age_group": "25_44", "sex": "male", "protection": "belt", "airbag": "not_deployed",
        "ejection": "not_ejected",
    ]

    @Published var values: [String: String] = PredictorModel.defaults
    @Published var speed = 35
    @Published var hour = 17
    @Published var vehicleAge = 8
    @Published private(set) var result: Prediction?
    @Published private(set) var profile: [ProfilePoint] = []
    @Published var vary = "hour"
    @Published private(set) var busy = false
    @Published private(set) var error: String?

    private var task: Task<Void, Never>?
    private var requestID = 0
    private var pendingKey: String?
    private(set) var hasRun = false
    /// Inputs the published result was computed for; differs from `inputKey` when it is stale.
    private(set) var resultKey: String?
    var isStale: Bool { resultKey != inputKey }

    var inputKey: String {
        values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            .joined(separator: "|") + "|\(speed)|\(hour)|\(vehicleAge)|\(vary)"
    }

    /// The listed scenario the inputs match, if any (see ScenarioPresets.swift).
    var activePreset: Preset? { Self.presets.first(where: isPresetActive) }

    func isPresetActive(_ p: Preset) -> Bool {
        speed == p.speed && hour == p.hour && vehicleAge == p.vehicleAge && Self.resolvedValues(p) == values
    }

    func apply(_ p: Preset) {
        // Presets are complete scenarios: anything they do not mention returns to the default.
        values = Self.resolvedValues(p)
        speed = p.speed
        hour = p.hour
        vehicleAge = p.vehicleAge
    }

    /// Back to the first scenario, which is the defaults.
    func reset() {
        values = Self.defaults
        speed = 35
        hour = 17
        vehicleAge = 8
    }

    func inputs() -> [String: Any] {
        var d: [String: Any] = values
        d["speed_limit"] = speed
        d["hour"] = hour
        d["vehicle_age"] = vehicleAge
        return d
    }

    /// Debounced: rapid slider moves trigger a single request.
    func schedule(engine: any PredictionServing) {
        let key = inputKey
        guard !engine.isReady || pendingKey != key else { return }
        requestID += 1
        let id = requestID
        task?.cancel()
        pendingKey = nil
        guard engine.isReady else {
            task = nil
            busy = false
            return
        }
        pendingKey = key
        busy = true
        let payload = inputs()
        let variable = vary
        task = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 220_000_000) }
            catch { return }
            guard !Task.isCancelled else { return }
            await self?.run(engine: engine, payload: payload, variable: variable, id: id, key: key)
        }
    }

    private func run(engine: any PredictionServing, payload: [String: Any], variable: String, id: Int, key: String) async {
        // A cancelled request may finish after its replacement. Only the owner of
        // the current request may publish results or clear the loading indicator.
        defer {
            if id == requestID {
                busy = false
                pendingKey = nil
                task = nil
            }
        }
        do {
            async let r = engine.predict(payload)
            async let p = engine.profile(payload, vary: variable)
            let (res, prof) = try await (r, p)
            guard !Task.isCancelled, id == requestID else { return }
            result = res
            profile = prof
            resultKey = key
            error = nil
            hasRun = true
        } catch {
            if !Task.isCancelled, id == requestID { self.error = error.localizedDescription }
        }
    }
}

/// Class shares of the model's training sample (CRSS 2019–2022), served in /meta.
/// The model's probabilities are on this scale, so it is the fair "typical" reference.
struct Baselines {
    let prior: [String: Double]

    init(meta: MLMeta?) {
        prior = meta?.classPrior ?? ["Uninjured": 0.687, "Minor": 0.249, "Serious": 0.054, "Fatal": 0.010]
    }

    func of(_ cls: String) -> Double { prior[cls] ?? 0 }
    var fatal: Double { of("Fatal") }
    var severe: Double { of("Serious") + of("Fatal") }
    var injured: Double { 1 - of("Uninjured") }
}

// MARK: - Screen

/// Results on the leading side and the list of ready-made scenarios on the trailing side, as in
/// Apple's inspector layouts: picking a scenario shows its result without scrolling.
struct PredictScreen: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var model: PredictorModel

    init(model: PredictorModel) {
        self.model = model
    }

    private var stateKey: String {
        model.inputKey + "|\(app.engine.isReady)"
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            HStack(alignment: .top, spacing: 18) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                        header
                        ScenarioBrief(model: model)
                        results
                    }
                    .padding(.leading, Theme.Spacing.gutter)
                    .padding(.top, 40)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.never)
                ScenarioLibrary(model: model, risks: app.scenarioRisks)
                    .frame(width: ScenarioLibrary.width)
                    .padding(.top, 38)
                    .padding(.bottom, 16)
                    .padding(.trailing, 14)
            }
        }
        .onChange(of: stateKey) { _, _ in model.schedule(engine: app.engine) }
        .onAppear {
            // Inputs can change while this screen is hidden (a snapshot run): refresh then.
            if app.engine.isReady && model.isStale && !model.busy {
                model.schedule(engine: app.engine)
            }
        }
    }

    private var header: some View {
        ScreenHeader(title: tr("predict.title")) {
            Text(tr("predict.subtitle"))
                .font(Theme.Typeface.body)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(2)
        } trailing: {
            EmptyView()
        }
    }

    @ViewBuilder
    private var results: some View {
        switch app.engine.state {
        case .ready:
            if let r = model.result {
                let base = Baselines(meta: app.engine.meta)
                ResultCard(prediction: r, base: base, busy: model.busy)
                if let drivers = r.riskDrivers {
                    RiskDriversCard(drivers: drivers)
                }
                ProfileCard(model: model, base: base)
                PredictFootnote()
            } else if let e = model.error {
                GlassCard {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                GlassCard {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(tr("predict.computing")).foregroundStyle(Theme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
        default:
            EngineStatusCard()
        }
    }
}

// MARK: - Shared glowing glass pieces

/// Luminous pill used inside glass cards without nesting another native glass lens.
struct PredictPill: View {
    let text: String
    var icon: String? = nil
    var dot: Color? = nil
    var tint: Color = .white

    var body: some View {
        HStack(spacing: 5.5) {
            if let dot {
                Circle()
                    .fill(dot)
                    .frame(width: 6.5, height: 6.5)
            }
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.inkSecondary)
            }
            Text(text)
                .font(Theme.Typeface.metric(11, weight: .semibold))
                .foregroundStyle(Theme.ink.opacity(0.9))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        // A flat tint without a rim: pills are labels, not controls.
        .background(Capsule().fill(Color.white.opacity(0.075)))
    }
}

// MARK: - Inputs
