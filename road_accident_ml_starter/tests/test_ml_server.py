"""End-to-end tests of the HTTP sidecar the macOS app launches."""
import json
import os
import statistics
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
APP_SERVER = ROOT.parent / "RoadRiskAtlas" / "ml" / "ml_server.py"


@pytest.fixture(scope="module")
def server(bundle_dir):
    env = {**os.environ, "ML_ROOT": str(ROOT), "PYTHONDONTWRITEBYTECODE": "1"}
    proc = subprocess.Popen([sys.executable, str(ROOT / "ml_server.py")], stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True, env=env)
    port = None
    deadline = time.time() + 120
    while time.time() < deadline and port is None:
        line = proc.stdout.readline()
        if line.startswith("ERROR="):
            proc.kill()
            pytest.fail(line)
        if line.startswith("PORT="):
            port = int(line.strip().split("=", 1)[1])
    if port is None:
        proc.kill()
        pytest.fail("sidecar never printed PORT=")
    yield f"http://127.0.0.1:{port}"
    proc.terminate()
    proc.wait(timeout=10)


def call(url, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(url + path, data=data, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status, json.loads(response.read())
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read())


def test_app_and_starter_servers_are_identical():
    assert APP_SERVER.read_bytes() == (ROOT / "ml_server.py").read_bytes()


def test_health_and_meta(server):
    assert call(server, "/health") == (200, {"ok": True})
    status, meta = call(server, "/meta")
    assert status == 200
    assert meta["classes"] == ["Uninjured", "Minor", "Serious", "Fatal"]
    assert meta["decision_policy"] == "selective_injury_triage"
    assert set(meta["feature_importance"]) == set(meta["features"])
    assert meta["metrics"]["triage"]["accuracy_decided"] >= 0.90
    assert "Phoenix" not in json.dumps(meta) and "STATS19" not in json.dumps(meta)


def test_predict_returns_probabilities_decision_and_drivers(server):
    _, meta = call(server, "/meta")
    status, result = call(server, "/predict", {"inputs": meta["default_scenario"]})
    assert status == 200
    assert sum(result["class_probabilities"].values()) == pytest.approx(1, abs=1e-9)
    assert result["decision"]["triage"] in {"injured", "uninjured", "uncertain"}
    drivers = result["risk_drivers"]
    assert drivers["method"] == "one_at_a_time_counterfactual" and len(drivers["drivers"]) == 14
    assert result["warnings"] == []


def test_invalid_requests_are_422_or_404(server):
    _, meta = call(server, "/meta")
    assert call(server, "/predict", {"inputs": {**meta["default_scenario"], "airbag": "maybe"}})[0] == 422
    assert call(server, "/predict", {"nope": 1})[0] == 422
    assert call(server, "/profile", {"inputs": meta["default_scenario"], "vary": "latitude"})[0] == 422
    assert call(server, "/nowhere")[0] == 404


def test_predict_batch_matches_single_predictions(server):
    _, meta = call(server, "/meta")
    rows = [meta["default_scenario"], {**meta["default_scenario"], "protection": "none", "hour": 2}]
    status, body = call(server, "/predict_batch", {"rows": rows})
    assert status == 200 and len(body["results"]) == 2
    for row, batched in zip(rows, body["results"]):
        _, single = call(server, "/predict", {"inputs": row})
        for cls, p in single["class_probabilities"].items():  # float32 batching moves the 8th digit
            assert batched["class_probabilities"][cls] == pytest.approx(p, abs=1e-6)
        assert "risk_drivers" not in batched  # the batch serves list figures, not explanations


def test_predict_batch_rejects_bad_rows(server):
    _, meta = call(server, "/meta")
    assert call(server, "/predict_batch", {"rows": []})[0] == 422
    assert call(server, "/predict_batch", {"rows": [meta["default_scenario"]] * 65})[0] == 422
    assert call(server, "/predict_batch", {"rows": [1]})[0] == 422
    assert call(server, "/predict_batch", {"rows": [{**meta["default_scenario"], "airbag": "maybe"}]})[0] == 422


def test_profile_over_hour_and_categories(server):
    _, meta = call(server, "/meta")
    status, body = call(server, "/profile", {"inputs": meta["default_scenario"], "vary": "hour"})
    assert status == 200 and [p["value"] for p in body["points"]] == list(range(24))
    status, body = call(server, "/profile", {"inputs": meta["default_scenario"], "vary": "age_group"})
    assert "unknown" not in [p["value"] for p in body["points"]]


def test_predict_latency_is_interactive(server):
    _, meta = call(server, "/meta")
    timings = []
    for hour in range(15):
        started = time.perf_counter()
        status, _ = call(server, "/predict", {"inputs": {**meta["default_scenario"], "hour": hour}})
        timings.append(time.perf_counter() - started)
        assert status == 200
    assert statistics.median(timings) < 0.5, timings
