#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_PKG_DIR="$MACOS_DIR/app"
BUILD_ROOT="$MACOS_DIR/build"
mkdir -p "$BUILD_ROOT"
STAGE="$(mktemp -d "$BUILD_ROOT/.package.XXXXXX")"
APP_BUNDLE="$STAGE/LiveSubtitle.app"
FINAL_APP="$BUILD_ROOT/LiveSubtitle.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_BIN_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

CERT_NAME="${CERT_NAME:-LiveSubtitle Local Dev}"

SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || echo 26.0)"
echo "[build_app] Building SwiftPM release binary (minos 15.0, sdk $SDK_VERSION)..."
cd "$APP_PKG_DIR"
swift build -c release \
  -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$SDK_VERSION"

BIN_PATH="$(swift build -c release --show-bin-path)/LiveSubtitleApp"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: Built executable not found at $BIN_PATH" >&2
  exit 1
fi

echo "[build_app] Assembling $APP_BUNDLE..."
mkdir -p "$MACOS_BIN_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_BIN_DIR/LiveSubtitleApp"
cp "$APP_PKG_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$MACOS_DIR/config.default.json" "$RESOURCES_DIR/config.default.json"

# Compile AppIcon.icon (macOS 26+ Light/Dark/Tinted in Assets.car + AppIcon.icns fallback for macOS 15+)
ICON_BUNDLE="$APP_PKG_DIR/Resources/AppIcon.icon"
ASSETS_CATALOG="$APP_PKG_DIR/Resources/Assets.xcassets"
ACTOOL_BIN="$(xcrun --find actool 2>/dev/null || true)"
if [[ -z "$ACTOOL_BIN" && -x "/Applications/Xcode.app/Contents/Developer/usr/bin/actool" ]]; then
  ACTOOL_BIN="/Applications/Xcode.app/Contents/Developer/usr/bin/actool"
fi
if [[ -d "$ICON_BUNDLE" && -n "$ACTOOL_BIN" ]]; then
  echo "[build_app] Compiling AppIcon.icon (macOS 15+ icns + macOS 26+ Light/Dark/Tinted)..."
  "$ACTOOL_BIN" "$ICON_BUNDLE" \
    --compile "$RESOURCES_DIR" \
    --platform macosx \
    --minimum-deployment-target 15.0 \
    --app-icon AppIcon \
    --enable-on-demand-resources NO \
    --output-partial-info-plist "$STAGE/assetcatalog_generated_info.plist" >/dev/null
  rm -f "$STAGE/assetcatalog_generated_info.plist"
elif [[ -d "$ASSETS_CATALOG" && -n "$ACTOOL_BIN" ]]; then
  echo "[build_app] Compiling Assets.xcassets..."
  "$ACTOOL_BIN" "$ASSETS_CATALOG" \
    --compile "$RESOURCES_DIR" \
    --platform macosx \
    --minimum-deployment-target 15.0 \
    --app-icon AppIcon \
    --enable-on-demand-resources NO \
    --output-partial-info-plist "$STAGE/assetcatalog_generated_info.plist" >/dev/null
  rm -f "$STAGE/assetcatalog_generated_info.plist"
else
  echo "[build_app] actool not found; copying precompiled AppIcon resources..."
  if [[ -f "$APP_PKG_DIR/Resources/Assets.car" ]]; then
    cp "$APP_PKG_DIR/Resources/Assets.car" "$RESOURCES_DIR/Assets.car"
  fi
  if [[ -f "$APP_PKG_DIR/Resources/AppIcon.icns" ]]; then
    cp "$APP_PKG_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
  fi
fi

BUNDLE_PYTHON="${BUNDLE_PYTHON:-0}"
INSTALL_APP="${INSTALL_APP:-1}"
for arg in "$@"; do
  if [[ "$arg" == "--bundle-python" ]]; then
    BUNDLE_PYTHON=1
  elif [[ "$arg" == "--no-install" ]]; then
    INSTALL_APP=0
  fi
done

# By default, keep LiveSubtitle.app lightweight (~2 MB) and use the host
# machine's system Python 3.12 (so each macOS 15/26+ machine installs its own
# matching mlx/mlx-metal wheel via setup_python.sh).
# Pass --bundle-python to embed a standalone relocatable Python runtime inside
# the .app bundle (note: for macOS 15 distribution, build on macOS 15 or fetch
# macosx_15_0_arm64 mlx/mlx-metal wheels).
if [[ "$BUNDLE_PYTHON" == "1" ]]; then
  BACKEND="$MACOS_DIR/backend"
  BUNDLED="$RESOURCES_DIR/backend"
  SITE="lib/python3.12/site-packages"
  if [[ ! -d "$BACKEND/.venv/$SITE" ]]; then
    echo "Run scripts/setup_python.sh first." >&2
    exit 1
  fi
  echo "[build_app] Bundling Python 3.12 and backend dependencies (--bundle-python)..."
  RUNTIME="$BUILD_ROOT/python/cpython-3.12-macos-aarch64-none"
  if [[ ! -x "$RUNTIME/bin/python3.12" ]]; then
    uv python install 3.12 --install-dir "$BUILD_ROOT/python" --no-bin --cache-dir "$BUILD_ROOT/uv-cache"
  fi
  if [[ ! -x "$RUNTIME/bin/python3.12" ]]; then
    RUNTIME="$(UV_PYTHON_INSTALL_DIR="$BUILD_ROOT/python" uv python find --managed-python --no-project 3.12)"
    RUNTIME="$(dirname "$(dirname "$RUNTIME")")"
  fi
  mkdir -p "$BUNDLED/engines" "$BUNDLED/runtime/bin" "$BUNDLED/runtime/$SITE"
  cp "$BACKEND/"*.py "$BUNDLED/"
  cp "$BACKEND/engines/"*.py "$BUNDLED/engines/"
  cp "$RUNTIME/bin/python3.12" "$BUNDLED/runtime/bin/"
  ln -s python3.12 "$BUNDLED/runtime/bin/python3"
  ln -s python3.12 "$BUNDLED/runtime/bin/python"
  rsync -a --exclude __pycache__ --exclude site-packages "$RUNTIME/lib/" "$BUNDLED/runtime/lib/"
  rsync -a --exclude __pycache__ --exclude '*.pyc' "$BACKEND/.venv/$SITE/" "$BUNDLED/runtime/$SITE/"
  for license in "$RUNTIME"/LICENSE*; do
    if [[ -f "$license" ]]; then cp "$license" "$BUNDLED/runtime/"; fi
  done
else
  echo "[build_app] Lightweight mode: bundling backend scripts only (using system-wide Python 3.12)."
  mkdir -p "$RESOURCES_DIR/backend/engines" "$RESOURCES_DIR/scripts"
  cp "$MACOS_DIR/backend/"*.py "$RESOURCES_DIR/backend/"
  cp "$MACOS_DIR/backend/engines/"*.py "$RESOURCES_DIR/backend/engines/"
  cp "$MACOS_DIR/scripts/setup_python.sh" "$RESOURCES_DIR/scripts/setup_python.sh"
  chmod +x "$RESOURCES_DIR/scripts/setup_python.sh"
fi

echo "[build_app] Signing bundle..."
if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
  echo "[build_app] Using local certificate: $CERT_NAME"
  codesign --force --deep --sign "$CERT_NAME" "$APP_BUNDLE"
else
  echo "[build_app] Local cert '$CERT_NAME' not found; using ad-hoc signature (-)."
  echo "[build_app] Tip: run macos/scripts/setup_cert.sh to avoid re-prompting TCC audio permission on rebuilds."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

if [[ "${VERIFY_SIGNATURE:-1}" == 1 ]]; then
  codesign --verify --verbose=2 "$APP_BUNDLE"
fi
# Only replace the previous build once packaging and signing have succeeded.
if [[ -d "$FINAL_APP" ]]; then
  mv "$FINAL_APP" "$STAGE/previous.app"
fi
if ! mv "$APP_BUNDLE" "$FINAL_APP"; then
  if [[ -d "$STAGE/previous.app" ]]; then mv "$STAGE/previous.app" "$FINAL_APP"; fi
  exit 1
fi
if [[ -d "$STAGE/previous.app" ]]; then
  rm -rf "$STAGE/previous.app"
fi
rmdir "$STAGE"
echo "[build_app] Build complete: $FINAL_APP"

if [[ "$INSTALL_APP" == "1" ]]; then
  if [[ -w "/Applications" ]]; then
    INSTALL_DIR="/Applications"
  else
    INSTALL_DIR="$HOME/Applications"
    mkdir -p "$INSTALL_DIR"
  fi
  INSTALLED_APP="$INSTALL_DIR/LiveSubtitle.app"
  if pgrep -x LiveSubtitleApp >/dev/null 2>&1; then
    echo "[build_app] Stopping running LiveSubtitleApp before replacing bundle..."
    pkill -x LiveSubtitleApp || true
    sleep 1
  fi
  echo "[build_app] Installing to $INSTALLED_APP..."
  rm -rf "$INSTALLED_APP"
  ditto "$FINAL_APP" "$INSTALLED_APP"
  touch "$INSTALLED_APP"

  LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
  if [[ -x "$LSREGISTER" ]]; then
    echo "[build_app] Registering with LaunchServices / Launchpad..."
    "$LSREGISTER" -f "$INSTALLED_APP"
  fi
  echo "[build_app] Installed and registered: $INSTALLED_APP"
fi
