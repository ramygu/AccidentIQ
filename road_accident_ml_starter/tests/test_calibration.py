import numpy as np
import pytest
from scipy.special import softmax

import calibration as cal


def test_blend_weight_endpoints_return_member_logits():
    a = np.array([[0.7, 0.2, 0.1]])
    b = np.array([[0.2, 0.5, 0.3]])
    assert np.allclose(softmax(cal.blend_logits(a, b, 1.0), axis=1), a)
    assert np.allclose(softmax(cal.blend_logits(a, b, 0.0), axis=1), b)
    with pytest.raises(ValueError):
        cal.blend_logits(a, b, 1.5)


def test_invalid_probabilities_are_rejected():
    with pytest.raises(ValueError):
        cal.checked_probabilities(np.array([[0.5, 0.6]]), 2)
    with pytest.raises(ValueError):
        cal.checked_probabilities(np.array([[np.nan, 1.0]]), 2)


def test_temperature_scaling_recovers_known_temperature():
    rng = np.random.default_rng(0)
    true_logits = rng.normal(size=(20_000, 4)) * 2
    y = np.array([rng.choice(4, p=p) for p in softmax(true_logits, axis=1)])
    overconfident = true_logits * 2.5  # a model whose logits are 2.5x too large
    t = cal.fit_temperature(overconfident, y)
    assert 2.2 < t < 2.8
    assert cal.log_loss(overconfident / t, y) < cal.log_loss(overconfident, y)


def test_blend_weight_search_prefers_the_better_member():
    rng = np.random.default_rng(1)
    logits = rng.normal(size=(5_000, 3)) * 2
    y = np.array([rng.choice(3, p=p) for p in softmax(logits, axis=1)])
    good, noise = softmax(logits, axis=1), softmax(rng.normal(size=logits.shape), axis=1)
    weight, scores = cal.fit_blend_weight(good, noise, y)
    assert weight >= 0.9 and scores[weight] == min(scores.values())


def test_artifact_validation():
    artifact = {"method": "hybrid_blend_temperature", "classes": ["a", "b"], "network_weight": 0.4, "temperature": 1.2}
    assert cal.validate_artifact(artifact, ["a", "b"]) == (0.4, 1.2)
    for bad in ({"method": "other"}, {"classes": ["b", "a"]}, {"network_weight": 2}, {"temperature": 0},
                {"temperature": True}):
        with pytest.raises(ValueError):
            cal.validate_artifact({**artifact, **bad}, ["a", "b"])


def test_ece_is_small_for_calibrated_and_large_for_miscalibrated():
    rng = np.random.default_rng(2)
    p = rng.uniform(size=50_000)
    calibrated = (rng.uniform(size=p.size) < p).astype(float)
    assert cal.expected_calibration_error(p, calibrated) < 0.01
    assert cal.expected_calibration_error(p, np.ones_like(p)) > 0.4
    bins = cal.reliability_bins(p, calibrated, n_bins=10)
    assert sum(b["count"] for b in bins) == p.size


def test_vector_calibration_reduces_shifted_class_log_loss():
    rng = np.random.default_rng(3)
    true_logits = rng.normal(size=(10_000, 4)) * 1.5
    y = np.array([rng.choice(4, p=p) for p in softmax(true_logits, axis=1)])
    shifted = true_logits * np.array([1.4, 0.8, 1.3, 0.9]) + np.array([0.4, -0.3, 0.2, -0.3])
    t = cal.fit_temperature(shifted, y)
    scale, bias = cal.fit_vector_calibration(shifted, y, temperature=t, reg=1e-4)
    p_scalar = cal.calibrated_probabilities(shifted, t)
    p_vec = cal.calibrated_probabilities(shifted, t, scale, bias)
    ll_scalar = cal.log_loss(np.log(np.clip(p_scalar, 1e-12, 1)), y)
    ll_vec = cal.log_loss(np.log(np.clip(p_vec, 1e-12, 1)), y)
    assert ll_vec < ll_scalar
    artifact = {"method": "hybrid_blend_temperature", "classes": ["a", "b", "c", "d"],
                "network_weight": 0.4, "temperature": t, "class_scale": scale, "class_bias": bias}
    assert cal.validate_artifact(artifact, ["a", "b", "c", "d"]) == (0.4, t)
    s_out, b_out = cal.validate_vector_params(artifact, 4)
    assert np.allclose(s_out, scale) and np.allclose(b_out, bias)
