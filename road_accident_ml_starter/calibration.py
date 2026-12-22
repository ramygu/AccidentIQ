"""Hybrid blending and temperature-scaling calibration (JSON-serialisable, no pickles).

The two members' probabilities are combined as a weighted geometric mean in log space,
``z = w * log p_network + (1 - w) * log p_trees``, and calibrated with a single
temperature: ``p = softmax(z / T)``. ``w`` is chosen on the first half of the validation
year; ``T`` on the second half. Both are frozen before the test year is scored.
"""
from __future__ import annotations

from collections.abc import Mapping, Sequence

import numpy as np
from scipy.optimize import minimize, minimize_scalar
from scipy.special import log_softmax, softmax

EPS = 1e-7
TEMPERATURE_BOUNDS = (0.05, 20.0)
SCALE_BOUNDS = (0.2, 5.0)
BIAS_BOUNDS = (-5.0, 5.0)


def checked_probabilities(p: np.ndarray, n_classes: int) -> np.ndarray:
    p = np.asarray(p, dtype=float)
    if p.ndim != 2 or p.shape[1] != n_classes or not len(p):
        raise ValueError("Probabilities must be a non-empty rows-by-classes matrix")
    if not np.isfinite(p).all() or (p < -1e-9).any() or (p > 1 + 1e-9).any():
        raise ValueError("Probabilities must be finite and within [0, 1]")
    if not np.allclose(p.sum(axis=1), 1.0, atol=1e-5):
        raise ValueError("Each probability row must sum to one")
    return np.clip(p, EPS, 1.0)


def blend_logits(p_network: np.ndarray, p_trees: np.ndarray, weight: float) -> np.ndarray:
    if not 0.0 <= weight <= 1.0:
        raise ValueError("Blend weight must be within [0, 1]")
    n = p_network.shape[1]
    a, b = checked_probabilities(p_network, n), checked_probabilities(p_trees, n)
    return weight * np.log(a) + (1.0 - weight) * np.log(b)


def log_loss(logits: np.ndarray, y: np.ndarray) -> float:
    return float(-log_softmax(logits, axis=1)[np.arange(len(y)), y].mean())


def fit_blend_weight(p_network: np.ndarray, p_trees: np.ndarray, y: np.ndarray,
                     grid: Sequence[float] = tuple(np.round(np.linspace(0, 1, 21), 2))) -> tuple[float, dict]:
    scores = {float(w): log_loss(blend_logits(p_network, p_trees, float(w)), y) for w in grid}
    best = min(scores, key=scores.get)
    return best, scores


def fit_temperature(logits: np.ndarray, y: np.ndarray) -> float:
    result = minimize_scalar(lambda log_t: log_loss(logits / np.exp(log_t), y),
                             bounds=tuple(np.log(TEMPERATURE_BOUNDS)), method="bounded")
    return float(np.exp(result.x))


def fit_vector_calibration(logits: np.ndarray, y: np.ndarray, temperature: float = 1.0,
                           reg: float = 1e-3) -> tuple[list[float], list[float]]:
    """Regularized per-class affine calibration on temperature-scaled logits."""
    scaled = np.asarray(logits, dtype=float) / float(temperature)
    k = scaled.shape[1]

    def objective(params: np.ndarray) -> float:
        log_s, bias = params[:k], params[k:]
        s = np.exp(np.clip(log_s, np.log(SCALE_BOUNDS[0]), np.log(SCALE_BOUNDS[1])))
        b = np.clip(bias, BIAS_BOUNDS[0], BIAS_BOUNDS[1])
        return log_loss(scaled * s + b, y) + reg * float(np.sum(log_s ** 2) + np.sum(b ** 2))

    res = minimize(objective, np.zeros(2 * k, dtype=float), method="BFGS")
    scale = np.exp(np.clip(res.x[:k], np.log(SCALE_BOUNDS[0]), np.log(SCALE_BOUNDS[1])))
    bias = np.clip(res.x[k:], BIAS_BOUNDS[0], BIAS_BOUNDS[1])
    # Center bias so softmax invariance stays canonical.
    bias = bias - float(np.mean(bias))
    return [float(v) for v in scale], [float(v) for v in bias]


def calibrated_probabilities(logits: np.ndarray, temperature: float,
                             class_scale: Sequence[float] | None = None,
                             class_bias: Sequence[float] | None = None) -> np.ndarray:
    if not np.isfinite(temperature) or not TEMPERATURE_BOUNDS[0] <= temperature <= TEMPERATURE_BOUNDS[1]:
        raise ValueError("Calibration temperature is outside the supported range")
    z = np.asarray(logits, dtype=float) / temperature
    if class_scale is not None:
        z = z * np.asarray(class_scale, dtype=float)
    if class_bias is not None:
        z = z + np.asarray(class_bias, dtype=float)
    return softmax(z, axis=1)


def validate_vector_params(artifact: Mapping, n_classes: int) -> tuple[np.ndarray | None, np.ndarray | None]:
    raw_scale = artifact.get("class_scale")
    raw_bias = artifact.get("class_bias")
    scale = None
    bias = None
    if raw_scale is not None:
        if not isinstance(raw_scale, Sequence) or isinstance(raw_scale, (str, bytes)) or len(raw_scale) != n_classes:
            raise ValueError("Calibration class_scale length must match number of classes")
        if any(isinstance(v, bool) or not isinstance(v, (int, float)) or not np.isfinite(v)
               or not SCALE_BOUNDS[0] <= v <= SCALE_BOUNDS[1] for v in raw_scale):
            raise ValueError("Calibration class_scale values are outside the supported range")
        scale = np.asarray(raw_scale, dtype=float)
    if raw_bias is not None:
        if not isinstance(raw_bias, Sequence) or isinstance(raw_bias, (str, bytes)) or len(raw_bias) != n_classes:
            raise ValueError("Calibration class_bias length must match number of classes")
        if any(isinstance(v, bool) or not isinstance(v, (int, float)) or not np.isfinite(v)
               or not BIAS_BOUNDS[0] <= v <= BIAS_BOUNDS[1] for v in raw_bias):
            raise ValueError("Calibration class_bias values are outside the supported range")
        bias = np.asarray(raw_bias, dtype=float)
    return scale, bias


def validate_artifact(artifact: Mapping, classes: Sequence[str]) -> tuple[float, float]:
    if artifact.get("method") != "hybrid_blend_temperature":
        raise ValueError("Unsupported calibration method")
    if list(artifact.get("classes", [])) != list(classes):
        raise ValueError("Calibration classes/order do not match the model")
    weight, temperature = artifact.get("network_weight"), artifact.get("temperature")
    for name, value in (("network_weight", weight), ("temperature", temperature)):
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not np.isfinite(value):
            raise ValueError(f"Calibration {name} must be a finite number")
    if not 0.0 <= weight <= 1.0:
        raise ValueError("Calibration network_weight must be within [0, 1]")
    if not TEMPERATURE_BOUNDS[0] <= temperature <= TEMPERATURE_BOUNDS[1]:
        raise ValueError("Calibration temperature is outside the supported range")
    validate_vector_params(artifact, len(classes))
    return float(weight), float(temperature)


def transform(p_network: np.ndarray, p_trees: np.ndarray, artifact: Mapping, classes: Sequence[str]) -> np.ndarray:
    weight, temperature = validate_artifact(artifact, classes)
    scale, bias = validate_vector_params(artifact, len(classes))
    return calibrated_probabilities(blend_logits(p_network, p_trees, weight), temperature, scale, bias)


# --- Calibration quality ------------------------------------------------------------------
def reliability_bins(prob: np.ndarray, outcome: np.ndarray, n_bins: int = 10,
                     strategy: str = "quantile") -> list[dict]:
    """Mean predicted vs observed frequency per bin (equal-count bins by default)."""
    prob, outcome = np.asarray(prob, dtype=float), np.asarray(outcome, dtype=float)
    if strategy == "quantile":
        edges = np.unique(np.quantile(prob, np.linspace(0, 1, n_bins + 1)))
    else:
        edges = np.linspace(0, 1, n_bins + 1)
    index = np.clip(np.searchsorted(edges, prob, side="right") - 1, 0, max(len(edges) - 2, 0))
    bins = []
    for b in range(max(len(edges) - 1, 1)):
        mask = index == b
        if mask.any():
            bins.append({"predicted": float(prob[mask].mean()), "observed": float(outcome[mask].mean()),
                         "count": int(mask.sum())})
    return bins


def expected_calibration_error(prob: np.ndarray, outcome: np.ndarray, n_bins: int = 15) -> float:
    """Count-weighted |predicted - observed| over equal-width probability bins."""
    bins = reliability_bins(prob, outcome, n_bins=n_bins, strategy="uniform")
    total = sum(b["count"] for b in bins)
    return float(sum(b["count"] * abs(b["predicted"] - b["observed"]) for b in bins) / max(total, 1))


def top_label_ece(probabilities: np.ndarray, y: np.ndarray, n_bins: int = 15) -> float:
    confidence = probabilities.max(axis=1)
    correct = (probabilities.argmax(axis=1) == y).astype(float)
    return expected_calibration_error(confidence, correct, n_bins)
