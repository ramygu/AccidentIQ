"""The app bundler must copy exactly the active bundle and the runtime code."""
import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT.parent / "RoadRiskAtlas" / "tools" / "bundle_ml.py"


def load_bundler():
    spec = importlib.util.spec_from_file_location("bundle_ml", TOOLS)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_bundle_ml_copies_the_active_model(bundle_dir, tmp_path):
    bundler = load_bundler()
    resources = tmp_path / "Resources"
    resources.mkdir()
    bundler.bundle_ml(ROOT, resources, ROOT.parent / "RoadRiskAtlas" / "ml" / "ml_server.py")
    ml = resources / "ml"
    selection = json.loads((ml / "active_model.json").read_text())
    model = ml / selection["model_directory"]
    for name in ("model_metadata.json", "network.pt", "trees.cbm", "preprocessor.json", "verification.json"):
        assert (model / name).is_file(), name
    for name in ("inference.py", "features.py", "tabular_nn.py", "calibration.py", "explain.py", "ml_server.py",
                 "requirements-inference.txt"):
        assert (ml / name).is_file(), name
    assert not list(ml.rglob("*.joblib")) and not list(ml.rglob("Phoenix*"))
    import sys
    sys.path.insert(0, str(ml))
    try:
        from inference import ModelBundle
        assert ModelBundle(model).verified_evaluation()["gates"]["passed"]
    finally:
        sys.path.remove(str(ml))
