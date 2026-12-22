"""Decision rules and transparent metrics for the CRSS hybrid model.

Every accuracy figure is reported next to the majority-class baseline on the *same*
rows, plus balanced accuracy and F1, so that class imbalance cannot make a weak model
look strong.
"""
from __future__ import annotations

from collections.abc import Sequence

import numpy as np
from sklearn.metrics import (average_precision_score, balanced_accuracy_score, brier_score_loss,
                             confusion_matrix, f1_score, precision_recall_fscore_support,
                             roc_auc_score)

from calibration import expected_calibration_error, reliability_bins, top_label_ece

TRIAGE_LABELS = ("uninjured", "uncertain", "injured")


# --- Decision rules ------------------------------------------------------------------------
def triage(p_injured: np.ndarray, low: float, high: float) -> np.ndarray:
    """Selective injury triage: decide only outside the uncertain band (low, high)."""
    if not 0.0 < low < high < 1.0:
        raise ValueError("Triage band must satisfy 0 < low < high < 1")
    p = np.asarray(p_injured, dtype=float)
    return np.where(p >= high, "injured", np.where(p <= low, "uninjured", "uncertain"))


def fit_triage_band(p_injured: np.ndarray, injured: np.ndarray, target_accuracy: float,
                    lows: Sequence[float] = tuple(np.round(np.arange(0.02, 0.50, 0.01), 2)),
                    highs: Sequence[float] = tuple(np.round(np.arange(0.51, 0.99, 0.01), 2))) -> dict:
    """Widest coverage whose decided-case accuracy reaches ``target_accuracy``."""
    p, y = np.asarray(p_injured, dtype=float), np.asarray(injured, dtype=int)
    best = None
    for low in lows:
        neg = p <= low
        for high in highs:
            pos = p >= high
            decided = neg | pos
            n = int(decided.sum())
            if n == 0:
                continue
            accuracy = float((y[pos] == 1).sum() + (y[neg] == 0).sum()) / n
            coverage = n / len(p)
            if accuracy >= target_accuracy and (best is None or coverage > best["coverage"] + 1e-12):
                best = {"low": float(low), "high": float(high), "coverage": coverage, "accuracy": accuracy}
    if best is None:
        raise ValueError(f"No triage band reaches {target_accuracy:.0%} accuracy on the tuning data")
    return best


def best_threshold(p: np.ndarray, y: np.ndarray, criterion: str) -> float:
    grid = np.round(np.arange(0.02, 0.99, 0.01), 2)
    if criterion == "f1":
        scores = [f1_score(y, p >= t, zero_division=0) for t in grid]
    elif criterion == "accuracy":
        scores = [float(np.mean((p >= t) == y)) for t in grid]
    else:
        raise ValueError(f"Unknown criterion {criterion}")
    return float(grid[int(np.argmax(scores))])


# --- Reports ----------------------------------------------------------------------------
def _weighted_mean(values: np.ndarray, weights: np.ndarray | None) -> float:
    return float(np.average(values, weights=weights))


def binary_report(y: np.ndarray, p: np.ndarray, threshold: float, weights: np.ndarray | None = None) -> dict:
    y, p = np.asarray(y, dtype=int), np.asarray(p, dtype=float)
    pred = (p >= threshold).astype(int)
    prevalence = _weighted_mean(y, weights)
    precision, recall, f1, _ = precision_recall_fscore_support(y, pred, average="binary", zero_division=0,
                                                               sample_weight=weights)
    tn, fp, fn, tp = confusion_matrix(y, pred, labels=[0, 1], sample_weight=weights).ravel()
    return {
        "threshold": float(threshold),
        "rows": int(len(y)),
        "prevalence": prevalence,
        "accuracy": _weighted_mean(pred == y, weights),
        "majority_baseline_accuracy": max(prevalence, 1 - prevalence),
        "precision": float(precision),
        "recall": float(recall),
        "f1": float(f1),
        "specificity": float(tn / max(tn + fp, 1e-12)),
        "balanced_accuracy": float(balanced_accuracy_score(y, pred, sample_weight=weights)),
        "macro_f1": float(f1_score(y, pred, average="macro", sample_weight=weights, zero_division=0)),
        "roc_auc": float(roc_auc_score(y, p, sample_weight=weights)),
        "pr_auc": float(average_precision_score(y, p, sample_weight=weights)),
        "brier": float(brier_score_loss(y, p, sample_weight=weights)),
        "ece": expected_calibration_error(p, y) if weights is None else None,
        "confusion_matrix": [[float(tn), float(fp)], [float(fn), float(tp)]],
        "confusion_matrix_order": ["negative", "positive"],
    }


def selective_report(injured: np.ndarray, p_injured: np.ndarray, low: float, high: float,
                     weights: np.ndarray | None = None) -> dict:
    y, p = np.asarray(injured, dtype=int), np.asarray(p_injured, dtype=float)
    decision = triage(p, low, high)
    decided = decision != "uncertain"
    w = None if weights is None else np.asarray(weights, dtype=float)
    wd = None if w is None else w[decided]
    yd, pred = y[decided], (decision[decided] == "injured").astype(int)
    share = _weighted_mean(yd, wd)
    precision, recall, f1, _ = precision_recall_fscore_support(yd, pred, average="binary", zero_division=0,
                                                               sample_weight=wd)
    tn, fp, fn, tp = confusion_matrix(yd, pred, labels=[0, 1], sample_weight=wd).ravel()
    abstained_y = y[~decided]
    return {
        "low": float(low),
        "high": float(high),
        "rows": int(len(y)),
        "decided_rows": int(decided.sum()),
        "coverage": _weighted_mean(decided, w),
        "accuracy_decided": _weighted_mean(pred == yd, wd),
        "majority_baseline_decided": max(share, 1 - share),
        "injured_share_decided": share,
        "balanced_accuracy_decided": float(balanced_accuracy_score(yd, pred, sample_weight=wd)),
        "precision_injured": float(precision),
        "recall_injured": float(recall),
        "f1_injured": float(f1),
        "macro_f1_decided": float(f1_score(yd, pred, average="macro", sample_weight=wd, zero_division=0)),
        "precision_uninjured": float(tn / max(tn + fn, 1e-12)),
        "recall_uninjured": float(tn / max(tn + fp, 1e-12)),
        "injured_share_abstained": float(abstained_y.mean()) if len(abstained_y) else None,
        "confusion_matrix_decided": [[float(tn), float(fp)], [float(fn), float(tp)]],
        "confusion_matrix_order": ["uninjured", "injured"],
        "roc_auc_all": float(roc_auc_score(y, p, sample_weight=w)),
        "pr_auc_all": float(average_precision_score(y, p, sample_weight=w)),
    }


def multiclass_report(y: np.ndarray, probabilities: np.ndarray, classes: Sequence[str],
                      prior: np.ndarray | None = None) -> dict:
    y = np.asarray(y, dtype=int)
    P = np.asarray(probabilities, dtype=float)
    pred = P.argmax(axis=1)
    labels = list(range(len(classes)))
    precision, recall, f1, support = precision_recall_fscore_support(y, pred, labels=labels, zero_division=0)
    counts = np.bincount(y, minlength=len(classes))
    clipped = np.clip(P, 1e-12, 1)
    report = {
        "rows": int(len(y)),
        "accuracy": float(np.mean(pred == y)),
        "majority_baseline_accuracy": float(counts.max() / counts.sum()),
        "balanced_accuracy": float(balanced_accuracy_score(y, pred)),
        "macro_f1": float(f1_score(y, pred, average="macro", zero_division=0)),
        "log_loss": float(-np.log(clipped[np.arange(len(y)), y]).mean()),
        "brier": float(np.mean(np.sum((P - np.eye(len(classes))[y]) ** 2, axis=1))),
        "top_label_ece": top_label_ece(P, y),
        "per_class": {
            c: {"precision": float(precision[i]), "recall": float(recall[i]), "f1-score": float(f1[i]),
                "support": float(support[i]),
                "roc_auc_ovr": float(roc_auc_score(y == i, P[:, i])) if 0 < counts[i] < len(y) else None,
                "pr_auc_ovr": float(average_precision_score(y == i, P[:, i])) if counts[i] else None,
                "ece": expected_calibration_error(P[:, i], (y == i).astype(float))}
            for i, c in enumerate(classes)},
        "confusion_matrix": confusion_matrix(y, pred, labels=labels).astype(float).tolist(),
        "confusion_matrix_order": list(classes),
        "reliability": {c: reliability_bins(P[:, i], (y == i).astype(float)) for i, c in enumerate(classes)},
    }
    if prior is not None:
        prior = np.clip(np.asarray(prior, dtype=float), 1e-12, 1)
        report["log_loss_prior_baseline"] = float(-np.log(prior[y]).mean())
    return report


def fit_selective_multiclass_threshold(probabilities: np.ndarray, y: np.ndarray,
                                       target_accuracy: float = 0.90,
                                       thresholds: Sequence[float] = tuple(np.round(np.arange(0.40, 0.99, 0.01), 2))) -> dict:
    """Lowest confidence threshold ``max(p) >= thr`` whose decided 4-class accuracy reaches ``target_accuracy``."""
    P = np.asarray(probabilities, dtype=float)
    y = np.asarray(y, dtype=int)
    conf = P.max(axis=1)
    pred = P.argmax(axis=1)
    for thr in thresholds:
        mask = conf >= thr
        if not mask.any():
            continue
        acc = float(np.mean(pred[mask] == y[mask]))
        if acc >= target_accuracy:
            return {"threshold": float(thr), "coverage": float(mask.mean()), "accuracy": acc}
    raise ValueError(f"No confidence threshold reaches {target_accuracy:.0%} 4-class accuracy")


def selective_multiclass_report(y: np.ndarray, probabilities: np.ndarray, threshold: float,
                                classes: Sequence[str]) -> dict:
    """4-class accuracy on high-confidence predictions (max probability >= threshold)."""
    y = np.asarray(y, dtype=int)
    P = np.asarray(probabilities, dtype=float)
    conf = P.max(axis=1)
    pred = P.argmax(axis=1)
    decided = conf >= threshold
    yd, pd_pred = y[decided], pred[decided]
    counts = np.bincount(yd, minlength=len(classes))
    return {
        "threshold": float(threshold),
        "rows": int(len(y)),
        "decided_rows": int(decided.sum()),
        "coverage": float(decided.mean()),
        "accuracy_decided": float(np.mean(pd_pred == yd)) if len(yd) else 0.0,
        "majority_baseline_decided": float(counts.max() / max(counts.sum(), 1)),
        "balanced_accuracy_decided": float(balanced_accuracy_score(yd, pd_pred)) if len(yd) else 0.0,
        "macro_f1_decided": float(f1_score(yd, pd_pred, average="macro", zero_division=0)) if len(yd) else 0.0,
    }
