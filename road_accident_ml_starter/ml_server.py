#!/usr/bin/env python3
"""Local inference sidecar for the AccidentIQ (Road Risk Atlas) macOS app.

* Binds to 127.0.0.1 on a free port and prints ``PORT=<n>`` on stdout once ready
  (or ``ERROR=<message>`` first if the model cannot be loaded).
* Serves the validated CRSS hybrid bundle through ``inference.ModelBundle`` only;
  no model logic is re-implemented here.
* Exits automatically when the parent process (the app) goes away.

Endpoints
  GET  /health
  GET  /meta
  POST /predict   {"inputs": {...}}                  (includes counterfactual risk drivers)
  POST /profile   {"inputs": {...}, "vary": "hour" | "speed_limit" | "age_group" | ...}
"""
from __future__ import annotations

import json
import os
import sys
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
ML_ROOT = Path(os.environ.get("ML_ROOT", HERE)).resolve()
sys.path.insert(0, str(ML_ROOT))

from inference import ModelBundleError, load_bundle, resolve_model_dir  # noqa: E402
from explain import risk_drivers  # noqa: E402
from features import coherence_issues  # noqa: E402

MAX_BODY_BYTES = 64 * 1024
MAX_BATCH_ROWS = 64  # the app scores its scenario list (34 rows) in one call
BUNDLE = None
BUNDLE_ERROR = None
LOCK = threading.Lock()

NUMERIC_PROFILES = {
    "hour": list(range(24)),
    "speed_limit": [15, 25, 35, 45, 55, 65, 75],
    "vehicle_age": [0, 2, 4, 6, 8, 10, 13, 16, 20, 25],
}


def get_bundle():
    global BUNDLE, BUNDLE_ERROR
    with LOCK:
        if BUNDLE is None:
            try:
                BUNDLE = load_bundle(resolve_model_dir(root=ML_ROOT))
                BUNDLE_ERROR = None
            except Exception as exc:  # reported to the UI instead of crashing the sidecar
                BUNDLE_ERROR = f"{type(exc).__name__}: {exc}"
                raise
        return BUNDLE


def active_model_info() -> dict:
    try:
        return json.loads((ML_ROOT / "active_model.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def feature_importance(bundle) -> dict | None:
    path = bundle.directory / "feature_importance.csv"
    try:
        out = {}
        for line in path.read_text(encoding="utf-8").splitlines()[1:]:
            name, _, value = line.partition(",")
            if name.strip():
                out[name.strip()] = float(value)
        return out or None
    except (OSError, ValueError):
        return None


def metrics_summary(bundle) -> dict | None:
    try:
        report = bundle.verified_evaluation()
    except (ModelBundleError, OSError, ValueError):
        return None
    if not report:
        return None
    multi = report["multiclass"]
    weighted_triage = report.get("selective_triage_survey_weighted") or {}
    weighted_severe = report.get("severe_binary_survey_weighted") or {}
    return {
        "year": report.get("test_year"),
        "rows": report.get("rows"),
        "gates": report.get("gates"),
        "triage": report["selective_triage"],
        "severe": report["severe_binary_accuracy_threshold"],
        "severe_alert": report["severe_binary_f1_threshold"],
        "injury_all_cases": report.get("injury_binary_all_cases"),
        "fatal": report.get("fatal_binary"),
        "multiclass": {k: multi[k] for k in (
            "accuracy", "majority_baseline_accuracy", "balanced_accuracy", "macro_f1", "log_loss",
            "log_loss_prior_baseline", "brier", "top_label_ece", "per_class", "confusion_matrix",
            "confusion_matrix_order", "reliability") if k in multi},
        "selective_multiclass": report.get("selective_multiclass"),
        "members": report.get("members_on_test"),
        "survey_weighted": {
            "triage_accuracy": weighted_triage.get("accuracy_decided"),
            "triage_coverage": weighted_triage.get("coverage"),
            "severe_accuracy": weighted_severe.get("accuracy"),
            "severe_roc_auc": weighted_severe.get("roc_auc"),
        },
        "caveats": report.get("caveats"),
    }


def meta() -> dict:
    b = get_bundle()
    info = active_model_info()
    m = b.meta
    return {
        "brand": info.get("brand") or m.get("brand"),
        "version": info.get("version") or m.get("version"),
        "model_type": m.get("model_type"),
        "features": b.features,
        "categorical_features": b.categoricals,
        "numeric_features": b.numerics,
        "feature_options": b.options,
        "numeric_bounds": {k: list(v) for k, v in b.bounds.items()},
        "feature_groups": m.get("feature_groups"),
        "feature_importance": feature_importance(b),
        "classes": b.classes.tolist(),
        "class_prior": m.get("class_prior"),
        "calibrated": b.calibrated,
        "decision_policy": b.decision_policy["type"],
        "decision_rule": b.decision_policy,
        "architecture": m.get("architecture"),
        "target": m.get("target"),
        "dataset": m.get("dataset"),
        "excluded_fields": m.get("excluded_fields"),
        "default_scenario": m.get("default_scenario"),
        "trained_at_utc": m.get("trained_at_utc"),
        "calibration_temperature": b.temperature,
        "network_weight": b.network_weight,
        "metrics": metrics_summary(b),
        "model_sha256": b.file_hashes.get("network.pt"),
        "trees_sha256": b.file_hashes.get("trees.cbm"),
        "note": info.get("reason"),
    }


def _probabilities(bundle, rows):
    return [r["class_probabilities"] for r in bundle.predict_many(rows)]


def predict_with_drivers(inputs) -> dict:
    b = get_bundle()
    result = b.predict_many([inputs])[0]
    result["warnings"] = coherence_issues(inputs)
    result["risk_drivers"] = None
    try:
        result["risk_drivers"] = risk_drivers(inputs, b.features, lambda rows: _probabilities(b, rows),
                                              b.meta["reference_inputs"])
    except Exception as exc:  # drivers are optional; a valid prediction must still be served
        print(f"risk drivers unavailable: {type(exc).__name__}: {exc}", file=sys.stderr, flush=True)
    return result


def predict_batch(rows) -> list[dict]:
    """Probabilities and triage for many scenarios in one forward pass, without risk drivers."""
    if not isinstance(rows, list) or not 1 <= len(rows) <= MAX_BATCH_ROWS:
        raise ValueError(f"rows must be a list of 1 to {MAX_BATCH_ROWS} input objects")
    if not all(isinstance(row, dict) for row in rows):
        raise ValueError("every row must be a JSON object")
    return get_bundle().predict_many(rows)


def profile_values(bundle, vary: str) -> list:
    if vary not in bundle.features:
        raise ValueError(f"Unknown feature: {vary}")
    if vary in NUMERIC_PROFILES:
        low, high = bundle.bounds[vary]
        return [v for v in NUMERIC_PROFILES[vary] if low <= v <= high]
    return [v for v in bundle.options[vary] if v != "unknown"]


def profile(inputs, vary: str) -> list[dict]:
    b = get_bundle()
    if not isinstance(inputs, dict):
        raise ValueError("inputs must be a JSON object")
    values = profile_values(b, vary)
    results = b.predict_many([{**inputs, vary: v} for v in values])
    return [{"value": v, **r} for v, r in zip(values, results)]


class Handler(BaseHTTPRequestHandler):
    server_version = "AccidentIQML/2.0"

    def log_message(self, *args):  # keep stdout clean for the PORT handshake
        pass

    def _send(self, code: int, body: dict) -> None:
        data = json.dumps(body).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _body(self) -> dict:
        length = int(self.headers.get("Content-Length", 0) or 0)
        if length < 0 or length > MAX_BODY_BYTES:
            raise ValueError("Request body is too large")
        body = json.loads(self.rfile.read(length) or b"{}")
        if not isinstance(body, dict):
            raise ValueError("Request body must be a JSON object")
        return body

    def do_GET(self):
        try:
            if self.path == "/health":
                get_bundle()
                self._send(200, {"ok": True})
            elif self.path == "/meta":
                self._send(200, meta())
            else:
                self._send(404, {"error": "not found"})
        except Exception as exc:
            self._send(503, {"error": f"{type(exc).__name__}: {exc}"})

    def do_POST(self):
        try:
            body = self._body()
            if self.path == "/predict":
                self._send(200, predict_with_drivers(body["inputs"]))
            elif self.path == "/predict_batch":
                self._send(200, {"results": predict_batch(body["rows"])})
            elif self.path == "/profile":
                vary = body["vary"]
                if not isinstance(vary, str):
                    raise ValueError("vary must be a feature name")
                self._send(200, {"vary": vary, "points": profile(body["inputs"], vary)})
            else:
                self._send(404, {"error": "not found"})
        except ModelBundleError as exc:
            self._send(503, {"error": str(exc)})
        except KeyError as exc:
            self._send(422, {"error": f"Missing field: {exc}"})
        except (ValueError, TypeError) as exc:
            self._send(422, {"error": str(exc)})
        except Exception as exc:
            traceback.print_exc(file=sys.stderr)
            self._send(500, {"error": f"{type(exc).__name__}: {exc}"})


def watch_parent():
    parent = os.getppid()
    while True:
        time.sleep(1.5)
        if os.getppid() != parent:
            os._exit(0)


def main():
    try:
        get_bundle()  # fail fast, with a readable message, if the model cannot be served
    except Exception:
        print(f"ERROR={BUNDLE_ERROR}", flush=True)
        # keep serving so the UI can display the error through /health
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=watch_parent, daemon=True).start()
    print(f"PORT={server.server_address[1]}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
