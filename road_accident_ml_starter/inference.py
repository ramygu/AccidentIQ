"""One validated inference path for the CRSS hybrid model.

The macOS sidecar (ml_server.py), the tests and the final test-year evaluation in
train_hybrid.py all score through ``ModelBundle``, so the verified metrics describe
exactly the artifacts that are served. Every artifact is hash-checked against
model_metadata.json before anything is loaded.
"""
from __future__ import annotations

import hashlib
import json
import os
from collections.abc import Mapping, Sequence
from functools import lru_cache
from pathlib import Path

import numpy as np
import pandas as pd

from calibration import blend_logits, calibrated_probabilities, validate_artifact, validate_vector_params
from features import validate_payload

PROJECT_ROOT = Path(__file__).resolve().parent
METADATA = "model_metadata.json"
ARTIFACTS = ("preprocessor.json", "network_config.json", "network.pt", "trees.cbm", "probability_calibration.json")
REQUIRED_CLASSES = ("Uninjured", "Minor", "Serious", "Fatal")
SEVERE = ("Serious", "Fatal")


class ModelBundleError(ValueError):
    """A model and its metadata cannot safely be served together."""


def sha256(path: Path) -> str:
    with Path(path).open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def preferred_model_directory(root: Path = PROJECT_ROOT) -> str:
    pointer = root / "active_model.json"
    try:
        selected = json.loads(pointer.read_text(encoding="utf-8"))
        path = selected["model_directory"]
        if not isinstance(path, str) or not path.strip():
            raise ValueError("empty model_directory")
        return path
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise ModelBundleError(f"Invalid active model selection ({pointer.name}): {exc}") from exc


def resolve_model_dir(default: str | None = None, root: Path = PROJECT_ROOT) -> Path:
    configured = os.environ.get("MODEL_DIR")
    path = Path(configured or default or preferred_model_directory(root)).expanduser()
    return path.resolve() if path.is_absolute() else (root / path).resolve()


def bundle_fingerprint(directory: Path) -> tuple:
    names = (METADATA, *ARTIFACTS, "verification.json")
    return tuple((n, (directory / n).stat().st_mtime_ns, (directory / n).stat().st_size)
                 for n in names if (directory / n).is_file())


@lru_cache(maxsize=4)
def _cached_bundle(directory: str, fingerprint: tuple) -> "ModelBundle":
    return ModelBundle(directory)


def load_bundle(directory: str | Path) -> "ModelBundle":
    path = Path(directory).expanduser()
    path = path.resolve() if path.is_absolute() else (PROJECT_ROOT / path).resolve()
    return _cached_bundle(str(path), bundle_fingerprint(path))


def validate_decision_policy(policy: Mapping) -> None:
    if not isinstance(policy, Mapping) or policy.get("type") != "selective_injury_triage":
        raise ModelBundleError("Unsupported decision policy")
    values = {k: policy.get(k) for k in ("low", "high", "severe_alert_threshold")}
    for key, value in values.items():
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not 0 < value < 1:
            raise ModelBundleError(f"Decision policy {key} must be strictly between 0 and 1")
    if not values["low"] < values["high"]:
        raise ModelBundleError("Decision policy needs low < high")


class ModelBundle:
    def __init__(self, directory: str | Path):
        self.directory = Path(directory).resolve()
        try:
            self._load()
        except ModelBundleError:
            raise
        except Exception as exc:  # any unreadable artifact is a bundle error, not a crash
            raise ModelBundleError(f"Cannot load model bundle at {self.directory}: {exc}") from exc

    # --- loading ---------------------------------------------------------------------------
    def _load(self) -> None:
        from tabular_nn import NetworkConfig, TabularPreprocessor, load_network

        meta = json.loads((self.directory / METADATA).read_text(encoding="utf-8"))
        self.meta = self.metadata = meta
        self.features = list(meta["features"])
        self.categoricals = list(meta["categorical_features"])
        self.numerics = list(meta["numeric_features"])
        self.classes = np.asarray(meta["classes"], dtype=str)
        self.options = {k: list(v) for k, v in meta["feature_options"].items()}
        self.bounds = {k: tuple(v) for k, v in meta["numeric_bounds"].items()}
        if (len(set(self.features)) != len(self.features) or self.features != self.categoricals + self.numerics
                or tuple(self.classes) != REQUIRED_CLASSES
                or set(self.options) != set(self.categoricals) or set(self.bounds) != set(self.numerics)):
            raise ModelBundleError("Invalid feature or class schema")

        recorded = meta.get("files") or {}
        self.file_hashes = {"metadata_sha256": sha256(self.directory / METADATA)}
        for name in ARTIFACTS:
            path = self.directory / name
            if not path.is_file():
                raise ModelBundleError(f"Bundle is missing {name}")
            digest = sha256(path)
            if recorded.get(name) != digest:
                raise ModelBundleError(f"{name} does not match the hash recorded in {METADATA}")
            self.file_hashes[name] = digest

        self.preprocessor = TabularPreprocessor.from_dict(
            json.loads((self.directory / "preprocessor.json").read_text(encoding="utf-8")))
        if list(self.preprocessor.categorical) != self.categoricals or list(self.preprocessor.numeric) != self.numerics:
            raise ModelBundleError("Preprocessor columns do not match metadata")
        if any(list(self.preprocessor.vocab[c]) != self.options[c] for c in self.categoricals):
            raise ModelBundleError("Preprocessor vocabulary does not match feature options")

        config = NetworkConfig.from_dict(json.loads((self.directory / "network_config.json").read_text(encoding="utf-8")))
        if (list(config.cardinalities) != self.preprocessor.cardinalities
                or config.numeric_width != self.preprocessor.numeric_width or config.n_classes != len(self.classes)):
            raise ModelBundleError("Network configuration does not match the preprocessor")
        import torch
        torch.set_num_threads(max(1, min(4, os.cpu_count() or 1)))
        self.network = load_network(self.directory / "network.pt", config)
        self.network_config = config

        from catboost import CatBoostClassifier
        self.trees = CatBoostClassifier()
        self.trees.load_model(str(self.directory / "trees.cbm"))
        if list(self.trees.feature_names_) != self.features:
            raise ModelBundleError("Tree model features do not match metadata order")
        if [int(c) for c in self.trees.classes_] != list(range(len(self.classes))):
            raise ModelBundleError("Tree model classes do not match metadata order")

        self.calibration = json.loads((self.directory / "probability_calibration.json").read_text(encoding="utf-8"))
        try:
            self.network_weight, self.temperature = validate_artifact(self.calibration, self.classes.tolist())
            self.class_scale, self.class_bias = validate_vector_params(self.calibration, len(self.classes))
        except ValueError as exc:
            raise ModelBundleError(str(exc)) from exc
        self.decision_policy = meta["decision_policy"]
        validate_decision_policy(self.decision_policy)
        # Fail at load time, not on the first request, if the scoring path is broken.
        self.predict(meta["default_scenario"])

    # --- scoring ---------------------------------------------------------------------------
    @property
    def calibrated(self) -> bool:
        return True

    def prepare(self, payload: Mapping[str, object]) -> pd.DataFrame:
        clean = validate_payload(payload, self.features, self.options, self.bounds)
        return pd.DataFrame([clean], columns=self.features)

    def frame(self, payloads: Sequence[Mapping[str, object]]) -> pd.DataFrame:
        rows = [validate_payload(p, self.features, self.options, self.bounds) for p in payloads]
        return pd.DataFrame(rows, columns=self.features)

    def member_probabilities(self, frame: pd.DataFrame) -> tuple[np.ndarray, np.ndarray]:
        from scipy.special import softmax

        from tabular_nn import predict_logits

        if list(frame.columns) != self.features:
            raise ValueError("Input feature order does not match the model")
        cat, num = self.preprocessor.transform(frame)
        p_network = softmax(predict_logits(self.network, cat, num).astype(float), axis=1)
        trees_input = frame.copy()
        for name in self.categoricals:
            trees_input[name] = trees_input[name].astype(str)
        p_trees = np.asarray(self.trees.predict_proba(trees_input), dtype=float)
        return p_network, p_trees

    def logits(self, frame: pd.DataFrame) -> np.ndarray:
        return blend_logits(*self.member_probabilities(frame), self.network_weight)

    def predict_proba(self, frame: pd.DataFrame) -> np.ndarray:
        return calibrated_probabilities(self.logits(frame), self.temperature, self.class_scale, self.class_bias)

    def decide(self, probabilities: np.ndarray) -> list[dict]:
        index = {c: i for i, c in enumerate(self.classes)}
        p = np.asarray(probabilities, dtype=float)
        injured = 1.0 - p[:, index["Uninjured"]]
        severe = p[:, index["Serious"]] + p[:, index["Fatal"]]
        low, high = self.decision_policy["low"], self.decision_policy["high"]
        alert = self.decision_policy["severe_alert_threshold"]
        out = []
        for inj, sev, fat in zip(injured, severe, p[:, index["Fatal"]]):
            triage = "injured" if inj >= high else ("uninjured" if inj <= low else "uncertain")
            out.append({"triage": triage, "p_injury": float(inj), "p_severe": float(sev), "p_fatal": float(fat),
                        "severe_alert": bool(sev >= alert), "band": [low, high],
                        "severe_alert_threshold": alert})
        return out

    def predict_many(self, payloads: Sequence[Mapping[str, object]]) -> list[dict]:
        frame = self.frame(payloads)
        p_network, p_trees = self.member_probabilities(frame)
        logits = blend_logits(p_network, p_trees, self.network_weight)
        raw = calibrated_probabilities(logits, 1.0)
        probabilities = calibrated_probabilities(logits, self.temperature, self.class_scale, self.class_bias)
        decisions = self.decide(probabilities)
        classes = self.classes.tolist()
        results = []
        for i, decision in enumerate(decisions):
            label = classes[int(np.argmax(probabilities[i]))]
            results.append({
                "severity": label,
                "probability_label": label,
                "class_probabilities": dict(zip(classes, map(float, probabilities[i]))),
                "model_scores": dict(zip(classes, map(float, raw[i]))),
                "members": {"network": dict(zip(classes, map(float, p_network[i]))),
                            "trees": dict(zip(classes, map(float, p_trees[i])))},
                "decision": decision,
                "calibrated": True,
                "decision_policy": self.decision_policy["type"],
            })
        return results

    def predict(self, payload: Mapping[str, object]) -> dict:
        result = self.predict_many([payload])[0]
        result["interpretation"] = ("Injury severity for one person, conditional on a police-reported crash; "
                                    "not the chance that a crash happens.")
        return result

    # --- verification ----------------------------------------------------------------------
    def verified_evaluation(self) -> dict | None:
        path = self.directory / "verification.json"
        if not path.exists():
            return None
        report = json.loads(path.read_text(encoding="utf-8"))
        frozen = report.get("frozen_files", {})
        expected = {METADATA: self.file_hashes["metadata_sha256"], **{n: self.file_hashes[n] for n in ARTIFACTS}}
        if frozen != expected:
            raise ModelBundleError("Saved verification does not match the active model bundle")
        return report
