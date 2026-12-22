"""Shared fixtures. Unit tests need no data; integration tests use the active bundle."""
from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))


def active_bundle_dir() -> Path | None:
    try:
        selected = json.loads((ROOT / "active_model.json").read_text(encoding="utf-8"))
        path = ROOT / selected["model_directory"]
    except (OSError, ValueError, KeyError):
        return None
    return path if (path / "model_metadata.json").is_file() else None


@pytest.fixture(scope="session")
def bundle_dir() -> Path:
    path = active_bundle_dir()
    if path is None:
        pytest.skip("No trained bundle selected in active_model.json (run train_hybrid.py)")
    return path


@pytest.fixture(scope="session")
def bundle(bundle_dir):
    from inference import load_bundle
    return load_bundle(bundle_dir)


@pytest.fixture()
def scenario(bundle) -> dict:
    return dict(bundle.meta["default_scenario"])
