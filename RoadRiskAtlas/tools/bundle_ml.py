#!/usr/bin/env python3
"""Package the active CRSS hybrid inference bundle for both Xcode and build_app.sh."""
import argparse
import json
import os
import shutil
from pathlib import Path

CODE = ("inference.py", "features.py", "tabular_nn.py", "calibration.py", "explain.py",
        "active_model.json", "requirements-inference.txt")
REQUIRED_ARTIFACTS = ("model_metadata.json", "preprocessor.json", "network_config.json", "network.pt",
                      "trees.cbm", "probability_calibration.json", "verification.json")
OPTIONAL_ARTIFACTS = ("feature_importance.csv", "validation_report.json", "plan.json", "training_history.json")


def bundle_ml(starter: Path, resources: Path, server: Path):
    starter = starter.resolve()
    selection = json.loads((starter / "active_model.json").read_text())
    model_dir = Path(selection["model_directory"])
    if model_dir.is_absolute() or ".." in model_dir.parts or model_dir == Path("."):
        raise ValueError("active_model.json must select a relative model directory")
    source = starter / model_dir

    code = [starter / name for name in CODE]
    artifacts = [source / name for name in REQUIRED_ARTIFACTS]
    artifacts += [source / name for name in OPTIONAL_ARTIFACTS if (source / name).is_file()]
    for path in code + artifacts + [server]:
        if not path.is_file():
            raise FileNotFoundError(f"Missing ML resource: {path}")

    destination = resources.resolve() / "ml"
    if destination == starter or starter.is_relative_to(destination):
        raise ValueError("Bundle output must not contain the ML source directory")
    # Generated output: clearing it prevents stale models surviving rebuilds.
    if destination.exists():
        shutil.rmtree(destination)
    target_model = destination / model_dir
    target_model.mkdir(parents=True)
    for path in code + [server]:
        shutil.copy2(path, destination / path.name)
    for path in artifacts:
        shutil.copy2(path, target_model / path.name)

    # Record existing local runtimes, preferring Application Support (outside TCC-protected
    # Desktop/Downloads folders) before the adjacent starter .venv.
    app_support_py = Path.home() / "Library/Application Support/AccidentIQ/venv/bin/python"
    candidates = [os.environ.get("RRA_PYTHON"), str(app_support_py), str(starter / ".venv/bin/python")]
    interpreters = list(dict.fromkeys(path for path in candidates if path and os.access(path, os.X_OK)))
    (resources / "runtime.json").write_text(json.dumps({"python": interpreters}, indent=2) + "\n")
    if not interpreters:
        print("warning: ML Python environment is missing. Run bash RoadRiskAtlas/setup_ml.sh before launching.")
    print(f"Bundled {selection.get('brand', '')} {selection.get('version', '')}: {destination}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--starter", required=True, type=Path)
    parser.add_argument("--resources", required=True, type=Path)
    args = parser.parse_args()
    bundle_ml(args.starter, args.resources, Path(__file__).resolve().parents[1] / "ml/ml_server.py")
