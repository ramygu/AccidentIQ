import Foundation

// MARK: - World data (WHO / World Bank, produced by tools/prepare_world_data.py)

struct WorldStats: Decodable {
    struct Source: Decodable {
        let rates: String
        let population: String
        let borders: String
        let note: String
    }

    let source: Source
    let years: [Int]
    let latestYear: Int
    let countries: [Country]
    let aggregates: [String: [Double?]]
}

struct Country: Decodable, Identifiable, Hashable {
    let iso: String
    let iso2: String
    let name: String
    let region: String
    let lat: Double
    let lon: Double
    let rate: [Double?]
    let deaths: [Double?]
    let low: Double?
    let high: Double?
    let male: Double?
    let female: Double?
    let population: Double?

    var id: String { iso }

    static func == (lhs: Country, rhs: Country) -> Bool { lhs.iso == rhs.iso }
    func hash(into hasher: inout Hasher) { hasher.combine(iso) }

    private static let arLocale = Locale(identifier: "ar")
    private static let enLocale = Locale(identifier: "en")
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var flagCache: [String: String] = [:]
    nonisolated(unsafe) private static var arNameCache: [String: String] = [:]
    nonisolated(unsafe) private static var enNameCache: [String: String] = [:]

    var flag: String {
        guard iso2.count == 2 else { return "🏳️" }
        Self.cacheLock.lock()
        if let cached = Self.flagCache[iso2] {
            Self.cacheLock.unlock()
            return cached
        }
        Self.cacheLock.unlock()
        let base: UInt32 = 127397
        let built = String(iso2.uppercased().unicodeScalars.compactMap { UnicodeScalar(base + $0.value) }.map(Character.init))
        Self.cacheLock.lock()
        Self.flagCache[iso2] = built
        Self.cacheLock.unlock()
        return built
    }

    var localizedName: String {
        guard iso2.count == 2 else { return name }
        let isAr = AppLanguage.current == .ar
        Self.cacheLock.lock()
        if let cached = isAr ? Self.arNameCache[iso2] : Self.enNameCache[iso2] {
            Self.cacheLock.unlock()
            return cached
        }
        Self.cacheLock.unlock()
        let resolved = (isAr ? Self.arLocale : Self.enLocale).localizedString(forRegionCode: iso2) ?? name
        Self.cacheLock.lock()
        if isAr {
            Self.arNameCache[iso2] = resolved
        } else {
            Self.enNameCache[iso2] = resolved
        }
        Self.cacheLock.unlock()
        return resolved
    }
}

struct GeoCountry: Decodable {
    let iso: String
    let iso2: String
    let name: String
    /// polygons -> rings -> flat [lon*100, lat*100, ...]
    let polys: [[[Int]]]
}

// MARK: - US CRSS aggregates (tools/prepare_us_stats.py)

/// Survey-weighted national estimates from NHTSA CRSS person records.
/// Every severity array is [fatal, serious, minor, uninjured] persons.
struct CrashStats: Decodable {
    let source: String
    let unit: String
    let years: [Int]
    let samplePersons: Int
    let sampleCrashes: Int
    let totalCrashes: Int
    let crashesByYear: [String: Int]
    let yearly: [String: [Int]]
    let dims: [String: [String: [Int]]]
    let heatmap: [[[Int]]]          // day (Sun..Sat) x hour x [fatal, serious, minor, uninjured]

    var sortedYears: [Int] { yearly.keys.compactMap(Int.init).sorted() }
    var span: String { ltrIsolated("\(years.first ?? 0)–\(years.last ?? 0)") }

    private func total(_ index: Int) -> Int {
        yearly.values.reduce(0) { $0 + ($1.count > index ? $1[index] : 0) }
    }

    var fatalPersons: Int { total(0) }
    var seriousPersons: Int { total(1) }
    var injuredPersons: Int { total(0) + total(1) + total(2) }
    var allPersons: Int { injuredPersons + total(3) }
}

// MARK: - ML sidecar payloads

/// Verified test-year report served by /meta (verification.json of the active bundle).
struct MLMetrics: Decodable {
    struct Gate: Decodable {
        let value: Double
        let minimum: Double
        let passed: Bool
    }

    struct Gates: Decodable {
        let checks: [String: Gate]
        let passed: Bool
    }

    /// Selective injury triage: decisions outside the uncertain band only.
    struct Triage: Decodable {
        let low: Double
        let high: Double
        let rows: Int
        let decidedRows: Int
        let coverage: Double
        let accuracyDecided: Double
        let majorityBaselineDecided: Double
        let balancedAccuracyDecided: Double
        let precisionInjured: Double
        let recallInjured: Double
        let f1Injured: Double
        let macroF1Decided: Double
        let rocAucAll: Double
        let prAucAll: Double
        let confusionMatrixDecided: [[Double]]

        enum CodingKeys: String, CodingKey {
            case low, high, rows, coverage
            case decidedRows = "decided_rows"
            case accuracyDecided = "accuracy_decided"
            case majorityBaselineDecided = "majority_baseline_decided"
            case balancedAccuracyDecided = "balanced_accuracy_decided"
            case precisionInjured = "precision_injured"
            case recallInjured = "recall_injured"
            case f1Injured = "f1_injured"
            case macroF1Decided = "macro_f1_decided"
            case rocAucAll = "roc_auc_all"
            case prAucAll = "pr_auc_all"
            case confusionMatrixDecided = "confusion_matrix_decided"
        }
    }

    /// One binary decision (severe vs minor) at a fixed threshold.
    struct Binary: Decodable {
        let threshold: Double
        let accuracy: Double
        let majorityBaselineAccuracy: Double
        let precision: Double
        let recall: Double
        let f1: Double
        let balancedAccuracy: Double
        let rocAuc: Double
        let prAuc: Double
        let ece: Double?
        let prevalence: Double
        let confusionMatrix: [[Double]]

        enum CodingKeys: String, CodingKey {
            case threshold, accuracy, precision, recall, f1, ece, prevalence
            case majorityBaselineAccuracy = "majority_baseline_accuracy"
            case balancedAccuracy = "balanced_accuracy"
            case rocAuc = "roc_auc"
            case prAuc = "pr_auc"
            case confusionMatrix = "confusion_matrix"
        }
    }

    struct ClassReport: Decodable {
        let precision: Double
        let recall: Double
        let f1: Double
        let support: Double
        let rocAuc: Double?
        let prAuc: Double?
        let ece: Double?
        enum CodingKeys: String, CodingKey {
            case precision, recall, support, ece
            case f1 = "f1-score"
            case rocAuc = "roc_auc_ovr"
            case prAuc = "pr_auc_ovr"
        }
    }

    struct ReliabilityBin: Decodable {
        let predicted: Double
        let observed: Double
        let count: Int
    }

    struct Multiclass: Decodable {
        let accuracy: Double
        let majorityBaselineAccuracy: Double
        let balancedAccuracy: Double
        let macroF1: Double
        let logLoss: Double
        let logLossPriorBaseline: Double?
        let brier: Double
        let topLabelEce: Double
        let perClass: [String: ClassReport]
        let confusionMatrix: [[Double]]
        let confusionMatrixOrder: [String]
        let reliability: [String: [ReliabilityBin]]?

        enum CodingKeys: String, CodingKey {
            case accuracy, brier, reliability
            case majorityBaselineAccuracy = "majority_baseline_accuracy"
            case balancedAccuracy = "balanced_accuracy"
            case macroF1 = "macro_f1"
            case logLoss = "log_loss"
            case logLossPriorBaseline = "log_loss_prior_baseline"
            case topLabelEce = "top_label_ece"
            case perClass = "per_class"
            case confusionMatrix = "confusion_matrix"
            case confusionMatrixOrder = "confusion_matrix_order"
        }
    }

    struct Fatal: Decodable {
        let rocAuc: Double
        let prAuc: Double
        let prevalence: Double
        enum CodingKeys: String, CodingKey {
            case prevalence
            case rocAuc = "roc_auc"
            case prAuc = "pr_auc"
        }
    }

    /// Network, trees and their blend scored on the same test year.
    struct Member: Decodable {
        let logLoss: Double
        let severeRocAuc: Double
        let injuryRocAuc: Double
        let fatalRocAuc: Double
        enum CodingKeys: String, CodingKey {
            case logLoss = "log_loss"
            case severeRocAuc = "severe_roc_auc"
            case injuryRocAuc = "injury_roc_auc"
            case fatalRocAuc = "fatal_roc_auc"
        }
    }

    struct SurveyWeighted: Decodable {
        let triageAccuracy: Double?
        let triageCoverage: Double?
        let severeAccuracy: Double?
        let severeRocAuc: Double?
        enum CodingKeys: String, CodingKey {
            case triageAccuracy = "triage_accuracy"
            case triageCoverage = "triage_coverage"
            case severeAccuracy = "severe_accuracy"
            case severeRocAuc = "severe_roc_auc"
        }
    }

    let year: Int?
    let rows: Int?
    let gates: Gates?
    let triage: Triage
    let severe: Binary
    let severeAlert: Binary?
    let fatal: Fatal?
    let multiclass: Multiclass
    let members: [String: Member]?
    let surveyWeighted: SurveyWeighted?
    let caveats: [String]?

    enum CodingKeys: String, CodingKey {
        case year, rows, gates, triage, severe, fatal, multiclass, members, caveats
        case severeAlert = "severe_alert"
        case surveyWeighted = "survey_weighted"
    }
}

/// Selective injury triage plus a severe-injury alert, tuned on 2023 H2.
struct MLDecisionRule: Decodable {
    let type: String
    let low: Double
    let high: Double
    let targetAccuracy: Double?
    let severeAlertThreshold: Double
    let severeAccuracyThreshold: Double?
    let tunedOn: String?

    enum CodingKeys: String, CodingKey {
        case type, low, high
        case targetAccuracy = "target_accuracy"
        case severeAlertThreshold = "severe_alert_threshold"
        case severeAccuracyThreshold = "severe_accuracy_threshold"
        case tunedOn = "tuned_on"
    }
}

struct MLArchitecture: Decodable {
    struct Network: Decodable {
        let type: String
        let dModel: Int
        let nBlocks: Int
        let dropout: Double
        let parameters: Int
        let bestEpoch: Int?
        let epochsTrained: Int?
        let device: String?
        let torch: String?
        enum CodingKeys: String, CodingKey {
            case type, dropout, parameters, device, torch
            case dModel = "d_model"
            case nBlocks = "n_blocks"
            case bestEpoch = "best_epoch"
            case epochsTrained = "epochs_trained"
        }
    }

    struct Trees: Decodable {
        let type: String
        let depth: Int
        let iterations: Int
    }

    struct Ensemble: Decodable {
        let method: String
        let networkWeight: Double
        let treesWeight: Double
        let temperature: Double
        enum CodingKeys: String, CodingKey {
            case method, temperature
            case networkWeight = "network_weight"
            case treesWeight = "trees_weight"
        }
    }

    let network: Network
    let trees: Trees
    let ensemble: Ensemble
}

struct MLDataset: Decodable {
    let name: String
    let years: String
    let rows: [String: Int]
    let splits: [String: String]
}

struct MLMeta: Decodable {
    let brand: String?
    let version: String?
    let modelType: String?
    let features: [String]
    let categoricalFeatures: [String]?
    let numericFeatures: [String]?
    let featureOptions: [String: [String]]
    let numericBounds: [String: [Double]]?
    let featureGroups: [String: [String]]?
    let featureImportance: [String: Double]?
    let classes: [String]
    let classPrior: [String: Double]?
    let calibrated: Bool
    let decisionPolicy: String
    let decisionRule: MLDecisionRule?
    let architecture: MLArchitecture?
    let dataset: MLDataset?
    let excludedFields: [String: String]?
    let trainedAtUtc: String?
    let metrics: MLMetrics?
    let modelSha256: String?
    let calibrationTemperature: Double?
    let networkWeight: Double?

    enum CodingKeys: String, CodingKey {
        case brand, version, features, classes, calibrated, metrics, architecture, dataset
        case modelType = "model_type"
        case categoricalFeatures = "categorical_features"
        case numericFeatures = "numeric_features"
        case featureOptions = "feature_options"
        case numericBounds = "numeric_bounds"
        case featureGroups = "feature_groups"
        case featureImportance = "feature_importance"
        case classPrior = "class_prior"
        case decisionPolicy = "decision_policy"
        case decisionRule = "decision_rule"
        case excludedFields = "excluded_fields"
        case trainedAtUtc = "trained_at_utc"
        case modelSha256 = "model_sha256"
        case calibrationTemperature = "calibration_temperature"
        case networkWeight = "network_weight"
    }

    var displayName: String {
        [brand, version].compactMap { $0 }.joined(separator: " ")
    }

    /// Feature group (road_time, vehicle_crash, person_protection) that holds `feature`.
    func group(of feature: String) -> String? {
        featureGroups?.first { $0.value.contains(feature) }?.key
    }
}

/// One-at-a-time counterfactual attribution against a typical recorded crash.
struct RiskDrivers: Decodable {
    struct Driver: Decodable, Identifiable {
        let group: String
        let features: [String]
        let effectSevere: Double
        let effectFatal: Double
        var id: String { group }

        enum CodingKeys: String, CodingKey {
            case group, features
            case effectSevere = "effect_severe"
            case effectFatal = "effect_fatal"
        }
    }

    let typicalSevere: Double
    let typicalFatal: Double
    let drivers: [Driver]

    enum CodingKeys: String, CodingKey {
        case drivers
        case typicalSevere = "typical_severe"
        case typicalFatal = "typical_fatal"
    }
}

/// The served decision for one person: selective injury triage and the severe alert.
struct TriageDecision: Decodable, Equatable {
    let triage: String            // "injured" | "uninjured" | "uncertain"
    let pInjury: Double
    let pSevere: Double
    let pFatal: Double
    let severeAlert: Bool
    let band: [Double]

    enum CodingKeys: String, CodingKey {
        case triage, band
        case pInjury = "p_injury"
        case pSevere = "p_severe"
        case pFatal = "p_fatal"
        case severeAlert = "severe_alert"
    }
}

struct Prediction: Decodable {
    let severity: String
    let modelScores: [String: Double]
    let classProbabilities: [String: Double]?
    let probabilityLabel: String?
    let calibrated: Bool
    let decisionPolicy: String
    let decision: TriageDecision?
    let members: [String: [String: Double]]?
    let warnings: [String]?
    let riskDrivers: RiskDrivers?

    enum CodingKeys: String, CodingKey {
        case severity, calibrated, decision, members, warnings
        case modelScores = "model_scores"
        case classProbabilities = "class_probabilities"
        case probabilityLabel = "probability_label"
        case decisionPolicy = "decision_policy"
        case riskDrivers = "risk_drivers"
    }

    /// Calibrated probability when available, raw model score otherwise.
    func probability(_ cls: String) -> Double {
        (classProbabilities ?? modelScores)[cls] ?? 0
    }

    var severeProbability: Double { probability("Serious") + probability("Fatal") }
    var injuryProbability: Double { 1 - probability("Uninjured") }
}

struct ProfilePoint: Decodable, Identifiable {
    let value: JSONScalar
    let prediction: Prediction
    var id: String { value.string }

    init(from decoder: Decoder) throws {
        value = try JSONScalar(from: decoder, key: "value")
        prediction = try Prediction(from: decoder)
    }
}

struct BatchResponse: Decodable {
    let results: [Prediction]
}

struct ProfileResponse: Decodable {
    let vary: String
    let points: [ProfilePoint]
}

/// A JSON value that can be a number or a string (feature codes).
struct JSONScalar: Hashable {
    let string: String
    var number: Double? { Double(string) }

    init(from decoder: Decoder, key: String) throws {
        struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        let c = try decoder.container(keyedBy: Key.self)
        let k = Key(stringValue: key)!
        if let s = try? c.decode(String.self, forKey: k) { string = s }
        else if let i = try? c.decode(Int.self, forKey: k) { string = String(i) }
        else {
            let d = try c.decode(Double.self, forKey: k)
            string = d.rounded() == d ? String(Int(d)) : String(d)
        }
    }
}

// MARK: - Language

enum AppLanguage: String, CaseIterable, Identifiable {
    case ar, en
    var id: String { rawValue }
    nonisolated(unsafe) static var current: AppLanguage = .ar
    var title: String { self == .ar ? "العربية" : "English" }
}
