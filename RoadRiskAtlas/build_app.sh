#!/usr/bin/env bash
# Builds "AccidentIQ.app" (native SwiftUI + SceneKit) with the ML engine bundled.
#
#   bash setup_ml.sh         first-time Python inference environment setup
#   ./build_app.sh            release build  -> dist/AccidentIQ.app
#   ./build_app.sh --debug    debug build (faster to compile)
#   ./build_app.sh --refresh  also re-download/re-aggregate the data sets first
#
# The active CRSS hybrid bundle (PyTorch network + CatBoost trees) and its inference code
# are copied from ../road_accident_ml_starter. At run time the app starts ml/ml_server.py
# with a Python that has torch, catboost, pandas, numpy and scipy (the Application Support
# runtime or the starter's .venv is recorded automatically; the app provisions one if needed).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
STARTER="${STARTER:-$HERE/../road_accident_ml_starter}"
CONFIG=release
REFRESH=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG=debug ;;
    --refresh) REFRESH=1 ;;
  esac
done

APP_NAME="AccidentIQ"
APP="$HERE/dist/$APP_NAME.app"
RES="$APP/Contents/Resources"

[ -f "$STARTER/active_model.json" ] || { echo "ML starter not found at $STARTER (set STARTER=...)"; exit 1; }
VENV_PY="$STARTER/.venv/bin/python"

if [ "$REFRESH" = 1 ]; then
  python3 "$HERE/tools/prepare_world_data.py"
  [ -x "$VENV_PY" ] && "$VENV_PY" "$HERE/tools/prepare_us_stats.py"
fi

echo "==> Compiling ($CONFIG)"
swift build -c "$CONFIG" --package-path "$HERE"
BIN="$(swift build -c "$CONFIG" --package-path "$HERE" --show-bin-path)/RoadRiskAtlas"

echo "==> Assembling bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES/data" "$RES/ml"
cp "$BIN" "$APP/Contents/MacOS/RoadRiskAtlas"
chmod +x "$APP/Contents/MacOS/RoadRiskAtlas"
cp "$HERE"/Resources/data/*.json "$RES/data/"
cp -R "$HERE/Resources/videos" "$RES/videos"

# --- Same active model and runtime configuration as the Xcode build.
python3 "$HERE/tools/bundle_ml.py" --starter "$STARTER" --resources "$RES"

# --- Icon: AppIcon.icon (Icon Composer) -> Assets.car with Default/Dark/Clear/Tinted
# renditions for macOS 26+, plus a generated AppIcon.icns for macOS 14-15.
if [ ! -f "$HERE/Resources/AppIcon.icon/icon.json" ]; then
  echo "==> Generating layered icon"
  swift "$HERE/tools/make_layered_icon.swift" "$HERE/Resources" || echo "(icon generation skipped)"
fi
[ -f "$HERE/Resources/AppIcon-1024.png" ] && cp "$HERE/Resources/AppIcon-1024.png" "$RES/AppIcon-1024.png"
if [ -f "$HERE/Resources/AppIcon.icon/icon.json" ]; then
  mkdir -p "$HERE/.build"
  xcrun actool "$HERE/Resources/AppIcon.icon" "$HERE/Resources/Assets.xcassets" \
    --compile "$RES" \
    --platform macosx \
    --minimum-deployment-target 14.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$HERE/.build/assetcatalog_info.plist" >/dev/null \
    || echo "(actool failed: app icon missing)"
elif [ -f "$HERE/Resources/AppIcon.icns" ]; then
  cp "$HERE/Resources/AppIcon.icns" "$RES/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>com.accidentiq.app</string>
  <key>CFBundleExecutable</key><string>RoadRiskAtlas</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>ar</string><string>en</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.education</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict>
</plist>
PLIST

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || echo "(codesign skipped)"
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true

echo "Done: $APP"
