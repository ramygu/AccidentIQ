import numpy as np
import pytest

import evaluation as ev


def test_triage_abstains_inside_the_band():
    out = ev.triage(np.array([0.05, 0.3, 0.5, 0.9]), 0.2, 0.8)
    assert out.tolist() == ["uninjured", "uncertain", "uncertain", "injured"]
    with pytest.raises(ValueError):
        ev.triage(np.array([0.5]), 0.8, 0.2)


def test_fitted_band_meets_target_accuracy():
    rng = np.random.default_rng(0)
    p = rng.uniform(size=20_000)
    y = (rng.uniform(size=p.size) < p).astype(int)
    band = ev.fit_triage_band(p, y, 0.9)
    report = ev.selective_report(y, p, band["low"], band["high"])
    assert report["accuracy_decided"] >= 0.9
    assert report["coverage"] == pytest.approx(band["coverage"])
    assert 0 < report["coverage"] < 1


def test_binary_report_exposes_majority_baseline():
    y = np.array([0] * 95 + [1] * 5)
    p = np.zeros(100)
    report = ev.binary_report(y, p, 0.5)
    assert report["accuracy"] == pytest.approx(0.95)
    assert report["majority_baseline_accuracy"] == pytest.approx(0.95)
    assert report["balanced_accuracy"] == pytest.approx(0.5)
    assert report["f1"] == 0.0


def test_multiclass_report_counts_and_prior_baseline():
    y = np.array([0, 1, 2, 3, 0, 0])
    P = np.eye(4)[y] * 0.9 + 0.025
    report = ev.multiclass_report(y, P, ["a", "b", "c", "d"], prior=np.array([0.5, 0.2, 0.2, 0.1]))
    assert report["accuracy"] == 1.0 and report["macro_f1"] == 1.0
    assert report["log_loss"] < report["log_loss_prior_baseline"]
    assert np.sum(report["confusion_matrix"]) == len(y)


def test_threshold_search():
    y = np.array([0, 0, 1, 1])
    p = np.array([0.1, 0.3, 0.6, 0.9])
    assert 0.3 < ev.best_threshold(p, y, "accuracy") <= 0.6
    with pytest.raises(ValueError):
        ev.best_threshold(p, y, "nope")


def test_selective_multiclass_reaches_target_accuracy():
    rng = np.random.default_rng(5)
    logits = rng.normal(size=(8_000, 4)) * 2.0
    P = np.exp(logits - logits.max(axis=1, keepdims=True))
    P /= P.sum(axis=1, keepdims=True)
    y = np.array([rng.choice(4, p=p) for p in P])
    fit = ev.fit_selective_multiclass_threshold(P, y, target_accuracy=0.90)
    report = ev.selective_multiclass_report(y, P, fit["threshold"], ["a", "b", "c", "d"])
    assert report["accuracy_decided"] >= 0.90
    assert 0 < report["coverage"] < 1
