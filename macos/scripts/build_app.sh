#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_PKG_DIR="$MACOS_DIR/app"
BUILD_ROOT="$MACOS_DIR/build"
APP_BUNDLE="$BUILD_ROOT/LiveSubtitle.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_BIN_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

CERT_NAME="${CERT_NAME:-LiveSubtitle Local Dev}"

echo "[build_app] Building SwiftPM release binary..."
cd "$APP_PKG_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/LiveSubtitleApp"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: Built executable not found at $BIN_PATH" >&2
  exit 1
fi

echo "[build_app] Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_BIN_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_BIN_DIR/LiveSubtitleApp"
cp "$APP_PKG_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$MACOS_DIR/config.default.json" "$RESOURCES_DIR/config.default.json"

echo "[build_app] Signing bundle..."
if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
  echo "[build_app] Using local certificate: $CERT_NAME"
  codesign --force --deep --sign "$CERT_NAME" "$APP_BUNDLE"
else
  echo "[build_app] Local cert '$CERT_NAME' not found; using ad-hoc signature (-)."
  echo "[build_app] Tip: run macos/scripts/setup_cert.sh to avoid re-prompting TCC audio permission on rebuilds."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

codesign --verify --verbose=2 "$APP_BUNDLE"
echo "[build_app] Build complete: $APP_BUNDLE"
