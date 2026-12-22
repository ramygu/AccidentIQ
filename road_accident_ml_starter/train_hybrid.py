"""Train, calibrate, verify and package the CRSS hybrid severity model.

Chronological protocol (the test year is scored exactly once, after every artifact is
frozen and hashed, through the same ModelBundle the app serves):

    train    2019-2022            fit the network, the trees and the preprocessor
    valid_a  2023 January-June    early stopping for both members, blend weight
    valid_b  2023 July-December   temperature, triage band, severe-alert threshold, importances
    test     2024                 final verification report and gates

    python train_hybrid.py --out experiments/crss_hybrid_v1 --activate
"""
from __future__ import annotations

import argparse
import hashlib
import json
import platform
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
import pandas as pd
from scipy.special import softmax

import calibration as cal
import evaluation as ev
from explain import GROUPS
from features import (CATEGORICAL, CLASSES, DEFAULT_SCENARIO, EXCLUDED_FIELDS, FEATURE_GROUPS, FEATURES,
                      NUMERIC, NUMERIC_BOUNDS, OPTIONS, engineer, target)

ROOT = Path(__file__).resolve().parent
BRAND, VERSION = "CRSS Hybrid", "2.0"
TRIAGE_TARGET_ACCURACY = 0.93  # tuned on valid_b with a strong margin above the 0.90 gate
MULTICLASS_SELECTIVE_TARGET = 0.91  # targets >= 90% verified 4-class accuracy on high-confidence cases
GATES = {
    "selective_triage_accuracy_min": 0.90,
    "selective_triage_coverage_min": 0.50,
    "selective_triage_balanced_accuracy_min": 0.80,
    "severe_binary_accuracy_min": 0.90,
    "severe_binary_roc_auc_min": 0.85,
}
SPLITS = {
    "train": "2019-2022",
    "valid_a": "2023 January-June (early stopping, blend weight)",
    "valid_b": "2023 July-December (temperature, decision thresholds, importances)",
    "test": "2024 (scored once, after freezing)",
}


def log(message: str) -> None:
    print(f"[{datetime.now():%H:%M:%S}] {message}", flush=True)


def sha256(path: Path) -> str:
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def write_json(path: Path, data: dict) -> None:
    path.write_text(json.dumps(data, indent=2, sort_keys=False, default=float) + "\n", encoding="utf-8")


# --- Data -------------------------------------------------------------------------------
def load_dataset(path: Path, quick: bool) -> dict[str, pd.DataFrame]:
    raw = pd.read_parquet(path)
    y = target(raw)
    keep = y.notna()
    raw, y = raw[keep].reset_index(drop=True), y[keep].astype(int).reset_index(drop=True)
    X = engineer(raw)
    frame = X.assign(_y=y.to_numpy(), _year=raw["YEAR"].to_numpy(), _month=raw["MONTH"].to_numpy(),
                     _weight=pd.to_numeric(raw["WEIGHT"], errors="coerce").fillna(0).to_numpy())
    splits = {
        "train": frame[frame._year.between(2019, 2022)],
        "valid_a": frame[(frame._year == 2023) & (frame._month <= 6)],
        "valid_b": frame[(frame._year == 2023) & (frame._month >= 7)],
        "test": frame[frame._year == 2024],
    }
    if quick:  # smoke-test mode: small, fast, never activated, and never reads the test year
        late_2023 = splits["valid_b"]
        splits["test"] = late_2023[late_2023._month >= 10]
        splits["valid_b"] = late_2023[late_2023._month < 10]
        splits = {k: v.sample(n=min(len(v), 40_000 if k == "train" else 12_000), random_state=0)
                  for k, v in splits.items()}
    return {k: v.reset_index(drop=True) for k, v in splits.items()}


def trees_frame(frame: pd.DataFrame) -> pd.DataFrame:
    out = frame[list(FEATURES)].copy()
    for name in CATEGORICAL:
        out[name] = out[name].astype(str)
    return out


# --- Members ----------------------------------------------------------------------------
def train_members(splits: dict, quick: bool) -> dict:
    import torch

    from catboost import CatBoostClassifier
    from tabular_nn import NetworkConfig, TabularPreprocessor, TrainConfig, best_device, predict_logits, train_network

    pre = TabularPreprocessor.fit(splits["train"], CATEGORICAL, NUMERIC, OPTIONS)
    arrays = {k: (*pre.transform(v), v._y.to_numpy()) for k, v in splits.items() if k != "test"}
    config = NetworkConfig(cardinalities=tuple(pre.cardinalities), numeric_width=pre.numeric_width,
                           n_classes=len(CLASSES), dropout=0.18)
    train_config = TrainConfig(
        learning_rate=2e-3, weight_decay=3e-4, batch_size=1024,
        max_epochs=4 if quick else 20, patience=3 if quick else 6,
        top_k_avg=1 if quick else 3, grad_clip=2.0, scheduler="onecycle",
    )
    device = best_device()
    log(f"Network: TabularResNet on {device} ({sum(p.numel() for p in __import__('tabular_nn').TabularResNet(config).parameters()):,} parameters)")
    started = time.time()
    network, history = train_network(arrays["train"], arrays["valid_a"], config, train_config, device=device, log=log)
    network_seconds = time.time() - started

    log("Trees: CatBoost multiclass")
    started = time.time()
    trees = CatBoostClassifier(
        loss_function="MultiClass", iterations=200 if quick else 2400, learning_rate=0.055, depth=8,
        l2_leaf_reg=8.0, random_strength=1.2, one_hot_max_size=16, random_seed=42, od_type="Iter", od_wait=120,
        thread_count=-1, verbose=250, allow_writing_files=False)
    trees.fit(trees_frame(splits["train"]), splits["train"]._y.to_numpy(), cat_features=list(CATEGORICAL),
              eval_set=(trees_frame(splits["valid_a"]), splits["valid_a"]._y.to_numpy()), use_best_model=True)
    trees_seconds = time.time() - started

    def members(name: str) -> tuple[np.ndarray, np.ndarray]:
        cat, num = pre.transform(splits[name])
        p_net = softmax(predict_logits(network, cat, num).astype(float), axis=1)
        p_tree = np.asarray(trees.predict_proba(trees_frame(splits[name])), dtype=float)
        return p_net, p_tree

    return {
        "preprocessor": pre, "config": config, "train_config": train_config, "network": network,
        "history": history, "trees": trees, "members": members, "device": str(device),
        "seconds": {"network": round(network_seconds), "trees": round(trees_seconds)},
        "torch_version": torch.__version__,
    }


# --- Reference scenario (for risk drivers) ------------------------------------------------
def joint_mode(frame: pd.DataFrame, columns: tuple[str, ...]) -> dict:
    rows = frame[list(columns)].dropna()
    if rows.empty:
        return {}
    top = rows.value_counts().index[0]
    top = top if isinstance(top, tuple) else (top,)
    return {c: (float(v) if c in NUMERIC else str(v)) for c, v in zip(columns, top)}


def reference_inputs(train: pd.DataFrame) -> dict:
    def typical(frame: pd.DataFrame) -> dict:
        ref: dict = {}
        for cols in GROUPS.values():
            ref.update({k: v for k, v in joint_mode(frame, cols).items() if k not in ref})
        for name in FEATURES:  # anything a group did not cover
            if name not in ref:
                ref[name] = float(frame[name].median()) if name in NUMERIC else str(frame[name].mode().iloc[0])
        return {f: ref[f] for f in FEATURES}

    return {"global": typical(train),
            "by_road_user": {u: typical(g) for u, g in train.groupby("road_user") if len(g) >= 200}}


# --- Importance ---------------------------------------------------------------------------
def permutation_importance(score_frame, frame: pd.DataFrame, y: np.ndarray, n: int = 30_000) -> dict:
    rng = np.random.default_rng(7)
    idx = rng.choice(len(frame), size=min(n, len(frame)), replace=False)
    sample, ys = frame.iloc[idx][list(FEATURES)].reset_index(drop=True), y[idx]
    base = cal.log_loss(np.log(np.clip(score_frame(sample), 1e-12, 1)), ys)
    out = {}
    for name in FEATURES:
        shuffled = sample.copy()
        shuffled[name] = rng.permutation(shuffled[name].to_numpy())
        out[name] = max(0.0, cal.log_loss(np.log(np.clip(score_frame(shuffled), 1e-12, 1)), ys) - base)
    total = sum(out.values()) or 1.0
    return {k: v / total for k, v in sorted(out.items(), key=lambda kv: -kv[1])}


# --- Reports ----------------------------------------------------------------------------
def full_report(P: np.ndarray, frame: pd.DataFrame, policy: dict, prior: np.ndarray) -> dict:
    y = frame._y.to_numpy()
    w = frame._weight.to_numpy()
    injured, severe = (y >= 1).astype(int), (y >= 2).astype(int)
    p_inj, p_sev = 1 - P[:, 0], P[:, 2] + P[:, 3]
    return {
        "rows": int(len(y)),
        "selective_triage": ev.selective_report(injured, p_inj, policy["low"], policy["high"]),
        "selective_triage_survey_weighted": ev.selective_report(injured, p_inj, policy["low"], policy["high"], w),
        "severe_binary_accuracy_threshold": ev.binary_report(severe, p_sev, policy["severe_accuracy_threshold"]),
        "severe_binary_f1_threshold": ev.binary_report(severe, p_sev, policy["severe_alert_threshold"]),
        "severe_binary_survey_weighted": ev.binary_report(severe, p_sev, policy["severe_accuracy_threshold"], w),
        "injury_binary_all_cases": ev.binary_report(injured, p_inj, 0.5),
        "fatal_binary": {"roc_auc": float(ev.roc_auc_score(y == 3, P[:, 3])),
                         "pr_auc": float(ev.average_precision_score(y == 3, P[:, 3])),
                         "prevalence": float((y == 3).mean())},
        "multiclass": ev.multiclass_report(y, P, CLASSES, prior),
        **(
            {"selective_multiclass": ev.selective_multiclass_report(
                y, P, policy["multiclass_confidence_threshold"], CLASSES)}
            if "multiclass_confidence_threshold" in policy else {}
        ),
    }


def member_summary(P: np.ndarray, y: np.ndarray) -> dict:
    return {"log_loss": cal.log_loss(np.log(np.clip(P, 1e-12, 1)), y),
            "severe_roc_auc": float(ev.roc_auc_score(y >= 2, P[:, 2] + P[:, 3])),
            "injury_roc_auc": float(ev.roc_auc_score(y >= 1, 1 - P[:, 0])),
            "fatal_roc_auc": float(ev.roc_auc_score(y == 3, P[:, 3]))}


def evaluate_gates(report: dict) -> dict:
    tri, sev = report["selective_triage"], report["severe_binary_accuracy_threshold"]
    checks = {
        "selective_triage_accuracy": (tri["accuracy_decided"], GATES["selective_triage_accuracy_min"]),
        "selective_triage_coverage": (tri["coverage"], GATES["selective_triage_coverage_min"]),
        "selective_triage_balanced_accuracy": (tri["balanced_accuracy_decided"],
                                               GATES["selective_triage_balanced_accuracy_min"]),
        "severe_binary_accuracy": (sev["accuracy"], GATES["severe_binary_accuracy_min"]),
        "severe_binary_roc_auc": (sev["roc_auc"], GATES["severe_binary_roc_auc_min"]),
        "beats_majority_on_decided_cases": (tri["accuracy_decided"] - tri["majority_baseline_decided"], 0.05),
        "beats_prior_log_loss": (report["multiclass"]["log_loss_prior_baseline"] - report["multiclass"]["log_loss"], 0.0),
    }
    gates = {k: {"value": float(v), "minimum": float(m), "passed": bool(v >= m)} for k, (v, m) in checks.items()}
    return {"checks": gates, "passed": all(g["passed"] for g in gates.values())}


# --- Main -------------------------------------------------------------------------------
def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--data", type=Path, default=ROOT / "data/crss/crss_persons.parquet")
    parser.add_argument("--out", type=Path, default=ROOT / "experiments/crss_hybrid_v1")
    parser.add_argument("--quick", action="store_true", help="small smoke-test run (never activated)")
    parser.add_argument("--activate", action="store_true", help="point active_model.json here if all gates pass")
    parser.add_argument("--force", action="store_true", help="overwrite an existing output directory")
    args = parser.parse_args(argv)

    out = args.out if args.out.is_absolute() else (Path.cwd() / args.out)
    if out.exists() and any(out.iterdir()) and not args.force:
        raise SystemExit(f"{out} already exists; pass --force to retrain into it")
    out.mkdir(parents=True, exist_ok=True)

    log(f"Loading {args.data}")
    splits = load_dataset(args.data, args.quick)
    counts = {k: int(len(v)) for k, v in splits.items()}
    log(f"Rows: {counts}")

    # The plan (protocol and gates) is written before any model sees the data.
    write_json(out / "plan.json", {
        "written_at_utc": datetime.now(timezone.utc).isoformat(), "splits": SPLITS, "rows": counts,
        "data_sha256": sha256(args.data), "triage_target_accuracy_on_valid_b": TRIAGE_TARGET_ACCURACY,
        "gates_on_test": GATES, "quick": args.quick,
        "notes": "Test year 2024 is scored once by train_hybrid.py after all artifacts are hashed.",
    })

    trained = train_members(splits, args.quick)
    members = trained["members"]
    p_net_a, p_tree_a = members("valid_a")
    p_net_b, p_tree_b = members("valid_b")
    y_a, y_b = splits["valid_a"]._y.to_numpy(), splits["valid_b"]._y.to_numpy()

    weight, weight_scores = cal.fit_blend_weight(p_net_a, p_tree_a, y_a)
    logits_b = cal.blend_logits(p_net_b, p_tree_b, weight)
    temperature = cal.fit_temperature(logits_b, y_b)
    class_scale, class_bias = cal.fit_vector_calibration(logits_b, y_b, temperature=temperature, reg=1e-3)
    P_b = cal.calibrated_probabilities(logits_b, temperature, class_scale, class_bias)
    log(f"Blend weight (network) {weight:.2f}; temperature {temperature:.4f}; "
        f"valid_b log loss {cal.log_loss(logits_b, y_b):.5f} -> "
        f"{cal.log_loss(logits_b / temperature, y_b):.5f} -> "
        f"{cal.log_loss(np.log(np.clip(P_b, 1e-12, 1)), y_b):.5f}")

    band = ev.fit_triage_band(1 - P_b[:, 0], (y_b >= 1).astype(int), TRIAGE_TARGET_ACCURACY)
    multi_band = ev.fit_selective_multiclass_threshold(P_b, y_b, MULTICLASS_SELECTIVE_TARGET)
    severe_b = (y_b >= 2).astype(int)
    policy = {
        "type": "selective_injury_triage",
        "low": band["low"], "high": band["high"],
        "target_accuracy": TRIAGE_TARGET_ACCURACY,
        "multiclass_confidence_threshold": multi_band["threshold"],
        "multiclass_target_accuracy": MULTICLASS_SELECTIVE_TARGET,
        "severe_alert_threshold": ev.best_threshold(P_b[:, 2] + P_b[:, 3], severe_b, "f1"),
        "severe_accuracy_threshold": ev.best_threshold(P_b[:, 2] + P_b[:, 3], severe_b, "accuracy"),
        "tuned_on": "2023 July-December",
        "description": ("Decide 'injured' when P(injury) >= high, 'uninjured' when <= low, otherwise abstain; "
                        "raise a severe alert when P(serious or fatal) >= severe_alert_threshold."),
    }
    log(f"Decision policy: {policy}")

    # --- freeze artifacts ------------------------------------------------------------
    import torch
    pre, config, trees = trained["preprocessor"], trained["config"], trained["trees"]
    write_json(out / "preprocessor.json", pre.to_dict())
    write_json(out / "network_config.json", config.to_dict())
    torch.save(trained["network"].state_dict(), out / "network.pt")
    trees.save_model(str(out / "trees.cbm"))
    write_json(out / "probability_calibration.json", {
        "method": "hybrid_blend_temperature", "classes": list(CLASSES),
        "network_weight": weight, "temperature": temperature,
        "class_scale": class_scale, "class_bias": class_bias,
        "blend_fitted_on": SPLITS["valid_a"], "temperature_fitted_on": SPLITS["valid_b"],
        "blend_search_log_loss": weight_scores,
    })
    write_json(out / "training_history.json", {"network": trained["history"],
                                               "trees_best_iteration": int(trees.get_best_iteration() or 0)})

    def score_frame(frame: pd.DataFrame) -> np.ndarray:
        cat, num = pre.transform(frame)
        from tabular_nn import predict_logits
        p_net = softmax(predict_logits(trained["network"], cat, num).astype(float), axis=1)
        p_tree = np.asarray(trees.predict_proba(trees_frame(frame)), dtype=float)
        return cal.calibrated_probabilities(cal.blend_logits(p_net, p_tree, weight), temperature,
                                            class_scale, class_bias)

    log("Permutation importance on valid_b")
    importance = permutation_importance(score_frame, splits["valid_b"], y_b, n=8_000 if args.quick else 30_000)
    (out / "feature_importance.csv").write_text(
        "feature,importance\n" + "".join(f"{k},{v:.6f}\n" for k, v in importance.items()), encoding="utf-8")
    tree_importance = dict(zip(trees.feature_names_, map(float, trees.get_feature_importance())))

    prior = np.bincount(splits["train"]._y, minlength=len(CLASSES)) / len(splits["train"])
    references = reference_inputs(splits["train"])
    artifacts = ("preprocessor.json", "network_config.json", "network.pt", "trees.cbm", "probability_calibration.json")
    n_params = sum(p.numel() for p in trained["network"].parameters())
    metadata = {
        "brand": BRAND, "version": VERSION,
        "model_type": "hybrid_tabular_resnet_catboost",
        "trained_at_utc": datetime.now(timezone.utc).isoformat(),
        "classes": list(CLASSES),
        "features": list(FEATURES), "categorical_features": list(CATEGORICAL), "numeric_features": list(NUMERIC),
        "feature_options": {k: list(v) for k, v in OPTIONS.items()},
        "numeric_bounds": {k: list(v) for k, v in NUMERIC_BOUNDS.items()},
        "feature_groups": {k: list(v) for k, v in FEATURE_GROUPS.items()},
        "target": {
            "unit": "person involved in a police-reported crash",
            "source_field": "INJ_SEV (KABCO)",
            "classes": {"Uninjured": "O - no apparent injury", "Minor": "C possible + B suspected minor",
                        "Serious": "A - suspected serious injury", "Fatal": "K - fatal injury"},
            "dropped": "5 injured/severity unknown, 6 died prior to crash, 9 unknown",
        },
        "dataset": {"name": "NHTSA Crash Report Sampling System (CRSS)", "years": "2019-2024",
                    "join": "accident + vehicle + person on CASENUM (non-motorists use the striking vehicle)",
                    "rows": counts, "splits": SPLITS},
        "excluded_fields": EXCLUDED_FIELDS,
        "architecture": {
            "network": {"type": "Tabular ResNet with entity embeddings", **config.to_dict(),
                        "parameters": int(n_params), "optimizer": "AdamW",
                        "learning_rate": trained["train_config"].learning_rate,
                        "weight_decay": trained["train_config"].weight_decay,
                        "scheduler": "OneCycleLR + top-3 checkpoint averaging", "batch_size": trained["train_config"].batch_size,
                        "epochs_trained": len(trained["history"]),
                        "best_epoch": int(np.argmin([h["valid_loss"] for h in trained["history"]]) + 1),
                        "device": trained["device"], "torch": trained["torch_version"],
                        "numeric_transform": "quantile-normal + missing indicator"},
            "trees": {"type": "CatBoost gradient-boosted trees", "depth": 8, "learning_rate": 0.055,
                      "l2_leaf_reg": 8.0, "random_strength": 1.2,
                      "iterations": int(trees.tree_count_), "one_hot_max_size": 16,
                      "importance": tree_importance},
            "ensemble": {"method": "weighted geometric blend of class probabilities + regularized vector temperature scaling",
                         "network_weight": weight, "trees_weight": round(1 - weight, 4),
                         "temperature": temperature, "class_scale": class_scale, "class_bias": class_bias},
            "training_seconds": trained["seconds"],
        },
        "decision_policy": policy,
        "class_prior": dict(zip(CLASSES, map(float, prior))),
        "reference_inputs": references,
        "default_scenario": DEFAULT_SCENARIO,
        "explain_groups": {k: list(v) for k, v in GROUPS.items()},
        "environment": {"python": platform.python_version(), "platform": platform.platform()},
        "files": {name: sha256(out / name) for name in artifacts},
    }
    write_json(out / "model_metadata.json", metadata)
    validation = full_report(P_b, splits["valid_b"], policy, prior)
    write_json(out / "validation_report.json", validation)

    # --- score the test year once, through the served code path -----------------------
    sys.path.insert(0, str(ROOT))
    from inference import ModelBundle
    bundle = ModelBundle(out)
    test = splits["test"]
    log(f"Scoring test year 2024 once ({len(test):,} rows)")
    P_test = bundle.predict_proba(test[list(FEATURES)].reset_index(drop=True))
    p_net_t, p_tree_t = bundle.member_probabilities(test[list(FEATURES)].reset_index(drop=True))
    report = full_report(P_test, test, policy, prior)
    gates = evaluate_gates(report)
    y_t = test._y.to_numpy()
    verification = {
        "model": f"{BRAND} {VERSION}", "test_year": 2024, "rows": int(len(test)),
        "scored_at_utc": datetime.now(timezone.utc).isoformat(),
        "frozen_files": {"model_metadata.json": sha256(out / "model_metadata.json"),
                         **{n: sha256(out / n) for n in artifacts}},
        "gates": gates,
        **report,
        "members_on_test": {"network": member_summary(p_net_t, y_t), "trees": member_summary(p_tree_t, y_t),
                            "hybrid": member_summary(P_test, y_t)},
        "caveats": [
            "Accuracy on all cases is dominated by the majority class: compare every accuracy with its "
            "majority_baseline field and read balanced accuracy, F1 and PR-AUC alongside it.",
            "The >= 90% triage accuracy holds on decided cases only; the model abstains on the rest "
            "(see coverage).",
            "CRSS oversamples injury crashes; unweighted metrics describe the CRSS sample, "
            "*_survey_weighted metrics use CRSS person weights as a national estimate.",
            "Police-reported KABCO severity and protection use are recorded at the scene and can be noisy.",
        ],
    }
    write_json(out / "verification.json", verification)
    log(f"Gates passed: {gates['passed']}")
    for name, g in gates["checks"].items():
        log(f"  {name}: {g['value']:.4f} (min {g['minimum']}) {'PASS' if g['passed'] else 'FAIL'}")

    if args.activate:
        if args.quick or not gates["passed"]:
            log("Not activating: quick run or a gate failed")
        else:
            relative = out.relative_to(ROOT) if out.is_relative_to(ROOT) else out
            write_json(ROOT / "active_model.json", {
                "brand": BRAND, "version": VERSION, "model_directory": str(relative),
                "reason": (f"{BRAND} {VERSION}: PyTorch Tabular ResNet + CatBoost hybrid trained on NHTSA CRSS "
                           f"2019-2022, calibrated on 2023, verified once on 2024. Selective injury triage "
                           f"accuracy {report['selective_triage']['accuracy_decided']:.1%} at "
                           f"{report['selective_triage']['coverage']:.1%} coverage; severe-vs-minor accuracy "
                           f"{report['severe_binary_accuracy_threshold']['accuracy']:.1%} "
                           f"(ROC-AUC {report['severe_binary_accuracy_threshold']['roc_auc']:.3f})."),
            })
            log("active_model.json updated")
    return 0 if gates["passed"] else 2


if __name__ == "__main__":
    sys.exit(main())
