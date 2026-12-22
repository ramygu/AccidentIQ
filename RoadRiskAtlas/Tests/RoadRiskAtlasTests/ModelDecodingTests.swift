import XCTest
@testable import RoadRiskAtlas

/// The sidecar's JSON shapes must keep decoding: a failure here blanks the Model screen.
final class ModelDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private let binary = """
    {"threshold": 0.49, "rows": 121431, "prevalence": 0.065, "accuracy": 0.941, "majority_baseline_accuracy": 0.935,
     "precision": 0.67, "recall": 0.19, "f1": 0.30, "specificity": 0.99, "balanced_accuracy": 0.593,
     "macro_f1": 0.63, "roc_auc": 0.904, "pr_auc": 0.47, "brier": 0.04, "ece": 0.0035,
     "confusion_matrix": [[100, 2], [8, 3]], "confusion_matrix_order": ["negative", "positive"]}
    """

    private var metricsJSON: String { """
    {"year": 2024, "rows": 121431,
     "gates": {"checks": {"selective_triage_accuracy": {"value": 0.916, "minimum": 0.9, "passed": true}}, "passed": true},
     "triage": {"low": 0.2, "high": 0.83, "rows": 121431, "decided_rows": 74550, "coverage": 0.614,
                "accuracy_decided": 0.916, "majority_baseline_decided": 0.768, "injured_share_decided": 0.232,
                "balanced_accuracy_decided": 0.831, "precision_injured": 0.948, "recall_injured": 0.674,
                "f1_injured": 0.788, "macro_f1_decided": 0.868, "precision_uninjured": 0.91, "recall_uninjured": 0.99,
                "injured_share_abstained": 0.43, "confusion_matrix_decided": [[50000, 700], [5500, 11000]],
                "confusion_matrix_order": ["uninjured", "injured"], "roc_auc_all": 0.867, "pr_auc_all": 0.789},
     "severe": \(binary), "severe_alert": \(binary), "injury_all_cases": \(binary),
     "fatal": {"roc_auc": 0.958, "pr_auc": 0.287, "prevalence": 0.0098},
     "multiclass": {"accuracy": 0.773, "majority_baseline_accuracy": 0.691, "balanced_accuracy": 0.421,
                    "macro_f1": 0.455, "log_loss": 0.552, "log_loss_prior_baseline": 0.806, "brier": 0.31,
                    "top_label_ece": 0.0076,
                    "per_class": {"Fatal": {"precision": 0.4, "recall": 0.1, "f1-score": 0.16, "support": 1195,
                                            "roc_auc_ovr": 0.958, "pr_auc_ovr": 0.287, "ece": 0.001},
                                  "Uninjured": {"precision": 0.8, "recall": 0.9, "f1-score": 0.85, "support": 83866,
                                                "roc_auc_ovr": null, "pr_auc_ovr": null, "ece": 0.004}},
                    "confusion_matrix": [[1, 0], [0, 1]], "confusion_matrix_order": ["Uninjured", "Fatal"],
                    "reliability": {"Fatal": [{"predicted": 0.01, "observed": 0.011, "count": 100000}]}},
     "members": {"network": {"log_loss": 0.556, "severe_roc_auc": 0.902, "injury_roc_auc": 0.865, "fatal_roc_auc": 0.955},
                 "hybrid": {"log_loss": 0.552, "severe_roc_auc": 0.903, "injury_roc_auc": 0.867, "fatal_roc_auc": 0.958}},
     "survey_weighted": {"triage_accuracy": 0.937, "triage_coverage": 0.631, "severe_accuracy": 0.984, "severe_roc_auc": 0.93},
     "caveats": ["Accuracy on all cases is dominated by the majority class."]}
    """ }

    func testVerifiedMetricsDecode() throws {
        let metrics = try decode(MLMetrics.self, metricsJSON)
        XCTAssertEqual(metrics.triage.accuracyDecided, 0.916, accuracy: 1e-9)
        XCTAssertEqual(metrics.triage.majorityBaselineDecided, 0.768, accuracy: 1e-9)
        XCTAssertEqual(metrics.severe.rocAuc, 0.904, accuracy: 1e-9)
        XCTAssertEqual(metrics.multiclass.perClass["Fatal"]?.rocAuc ?? 0, 0.958, accuracy: 1e-9)
        XCTAssertNil(metrics.multiclass.perClass["Uninjured"]?.rocAuc)
        XCTAssertEqual(metrics.multiclass.reliability?["Fatal"]?.first?.count, 100_000)
        XCTAssertEqual(metrics.members?["hybrid"]?.logLoss ?? 0, 0.552, accuracy: 1e-9)
        XCTAssertTrue(metrics.gates?.passed ?? false)
    }

    func testMetaDecodesHybridArchitectureAndPolicy() throws {
        let meta = try decode(MLMeta.self, """
        {"brand": "CRSS Hybrid", "version": "1.0", "model_type": "hybrid_tabular_resnet_catboost",
         "features": ["road_user", "hour"], "categorical_features": ["road_user"], "numeric_features": ["hour"],
         "feature_options": {"road_user": ["car", "pedestrian"]}, "numeric_bounds": {"hour": [0, 23]},
         "feature_groups": {"vehicle_crash": ["road_user"], "road_time": ["hour"]},
         "feature_importance": {"road_user": 0.9, "hour": 0.1},
         "classes": ["Uninjured", "Minor", "Serious", "Fatal"],
         "class_prior": {"Uninjured": 0.687, "Minor": 0.249, "Serious": 0.054, "Fatal": 0.010},
         "calibrated": true, "decision_policy": "selective_injury_triage",
         "decision_rule": {"type": "selective_injury_triage", "low": 0.2, "high": 0.83, "target_accuracy": 0.92,
                           "severe_alert_threshold": 0.24, "severe_accuracy_threshold": 0.49, "tuned_on": "2023 July-December"},
         "architecture": {"network": {"type": "Tabular ResNet", "d_model": 192, "n_blocks": 4, "dropout": 0.15,
                                      "parameters": 615049, "best_epoch": 8, "epochs_trained": 13, "device": "mps"},
                          "trees": {"type": "CatBoost", "depth": 8, "iterations": 517},
                          "ensemble": {"method": "blend", "network_weight": 0.35, "trees_weight": 0.65, "temperature": 0.966}},
         "dataset": {"name": "NHTSA CRSS", "years": "2019-2024", "rows": {"train": 515000, "test": 121431},
                     "splits": {"train": "2019-2022"}},
         "excluded_fields": {"HOSPITAL": "outcome"},
         "calibration_temperature": 0.966, "network_weight": 0.35, "metrics": \(metricsJSON)}
        """)
        XCTAssertEqual(meta.displayName, "CRSS Hybrid 1.0")
        XCTAssertEqual(meta.decisionRule?.high ?? 0, 0.83, accuracy: 1e-9)
        XCTAssertEqual(meta.architecture?.trees.iterations, 517)
        XCTAssertEqual(meta.group(of: "hour"), "road_time")
        XCTAssertEqual(Baselines(meta: meta).severe, 0.064, accuracy: 1e-9)
        XCTAssertEqual(meta.metrics?.year, 2024)
    }

    func testPredictionDecodesDecisionMembersAndDrivers() throws {
        let base = """
        "severity": "Uninjured", "calibrated": true, "decision_policy": "selective_injury_triage",
        "model_scores": {"Uninjured": 0.7, "Minor": 0.22, "Serious": 0.06, "Fatal": 0.02},
        "class_probabilities": {"Uninjured": 0.71, "Minor": 0.22, "Serious": 0.055, "Fatal": 0.015},
        "probability_label": "Uninjured"
        """
        let without = try decode(Prediction.self, "{\(base), \"risk_drivers\": null}")
        XCTAssertNil(without.riskDrivers)
        XCTAssertNil(without.decision)

        let with = try decode(Prediction.self, """
        {\(base), "warnings": [],
         "decision": {"triage": "uncertain", "p_injury": 0.29, "p_severe": 0.07, "p_fatal": 0.015,
                      "severe_alert": false, "band": [0.2, 0.83], "severe_alert_threshold": 0.24},
         "members": {"network": {"Uninjured": 0.7, "Minor": 0.2, "Serious": 0.08, "Fatal": 0.02}},
         "risk_drivers": {"method": "one_at_a_time_counterfactual", "reference": "typical_recorded_crash",
          "typical_severe": 0.05, "typical_fatal": 0.008,
          "drivers": [{"group": "protection", "features": ["protection"], "effect_severe": 0.031, "effect_fatal": 0.006}]}}
        """)
        XCTAssertEqual(with.decision?.triage, "uncertain")
        XCTAssertEqual(with.decision?.band, [0.2, 0.83])
        XCTAssertEqual(with.severeProbability, 0.07, accuracy: 1e-9)
        XCTAssertEqual(with.injuryProbability, 0.29, accuracy: 1e-9)
        XCTAssertEqual(with.riskDrivers?.drivers.first?.id, "protection")
        XCTAssertEqual(with.members?["network"]?["Fatal"] ?? 0, 0.02, accuracy: 1e-9)
    }

    @MainActor
    func testCrashStatsDecodeFromBundledFile() throws {
        let url = try XCTUnwrap(AppState.dataURL("us_stats.json"))
        let stats = try JSONDecoder().decode(CrashStats.self, from: Data(contentsOf: url))
        XCTAssertEqual(stats.sortedYears.first, 2019)
        XCTAssertTrue(stats.yearly.values.allSatisfy { $0.count == 4 })
        XCTAssertEqual(stats.heatmap.count, 7)
        XCTAssertGreaterThan(stats.injuredPersons, stats.fatalPersons)
        for key in FeatureLabels.statsKeys {
            XCTAssertNotNil(stats.dims[key], key)
        }
    }
}
