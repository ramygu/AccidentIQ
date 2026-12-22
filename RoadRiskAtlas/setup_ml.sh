#!/usr/bin/env bash
# Install the native app's inference runtime (PyTorch + CatBoost) in Application Support (TCC-safe and
# relocation-proof) as well as the adjacent ML project's .venv.
# Run again after moving the project or installing it on another Mac.
# Override the base interpreter with RRA_SETUP_PYTHON=/path/to/python3.12.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
STARTER="${STARTER:-$HERE/../road_accident_ml_starter}"
[ -f "$STARTER/active_model.json" ] || { echo "ML project not found: $STARTER" >&2; exit 1; }
STARTER="$(cd "$STARTER" && pwd)"
APP_SUPPORT_VENV="${RRA_APP_VENV:-$HOME/Library/Application Support/AccidentIQ/venv}"

supported_python() {
  [ -x "$1" ] && "$1" -c 'import sys; raise SystemExit(sys.version_info < (3, 11))' >/dev/null 2>&1
}

healthy_venv() {
  supported_python "$1/bin/python" && "$1/bin/python" -c 'import pip' >/dev/null 2>&1
}

resolve_base_python() {
  local base_py="${RRA_SETUP_PYTHON:-}"
  if [ -n "$base_py" ]; then
    supported_python "$base_py" || { echo "RRA_SETUP_PYTHON must be an executable Python 3.11 or newer." >&2; exit 1; }
    printf '%s\n' "$base_py"
    return 0
  fi
  # Prefer versions with mature native ML wheels over the OS-provided Python.
  local candidate
  for candidate in \
    /Library/Frameworks/Python.framework/Versions/3.12/bin/python3 \
    /opt/homebrew/bin/python3.12 /usr/local/bin/python3.12 \
    /Library/Frameworks/Python.framework/Versions/3.13/bin/python3 \
    /opt/homebrew/bin/python3.13 /usr/local/bin/python3.13 \
    /Library/Frameworks/Python.framework/Versions/3.11/bin/python3 \
    /opt/homebrew/bin/python3.11 /usr/local/bin/python3.11 \
    /opt/homebrew/bin/python3 /usr/local/bin/python3 \
    "$(command -v python3 || true)"; do
    if supported_python "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  echo "Install Python 3.11 or newer, then run setup_ml.sh again." >&2
  exit 1
}

ensure_venv() {
  local target_dir="$1"
  local venv_py="$target_dir/bin/python"
  if ! healthy_venv "$target_dir"; then
    local base_py
    base_py="$(resolve_base_python)"
    echo "Creating ML runtime at $target_dir with $base_py"
    rm -rf "$target_dir"
    mkdir -p "$(dirname "$target_dir")"
    "$base_py" -m venv "$target_dir"
  fi
  supported_python "$venv_py" || { echo "The ML virtual environment needs Python 3.11 or newer: $venv_py" >&2; exit 1; }
  "$venv_py" -m pip install --only-binary=:all: -r "$STARTER/requirements-inference.txt"
}

ensure_venv "$APP_SUPPORT_VENV"
ensure_venv "$STARTER/.venv"
VENV_PY="$APP_SUPPORT_VENV/bin/python"

# Validate the real selected model: artifact hashes, calibration, prediction path, verification.
PYTHONDONTWRITEBYTECODE=1 "$VENV_PY" - "$STARTER" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
from inference import load_bundle, resolve_model_dir

bundle = load_bundle(resolve_model_dir())
result = bundle.predict(bundle.meta["default_scenario"])
report = bundle.verified_evaluation()
gates = "passed" if report and report["gates"]["passed"] else "NOT verified"
print(f"ML ready: {bundle.meta['brand']} {bundle.meta['version']} ({bundle.directory.name}); "
      f"triage={result['decision']['triage']}; verification gates {gates}")
print(f"Python: {sys.executable}")
PY
