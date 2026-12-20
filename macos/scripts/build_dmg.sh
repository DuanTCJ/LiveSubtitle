#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

APP_PATH="${1:-$MACOS_DIR/build/LiveSubtitle.app}"
OUT_DMG="${2:-$MACOS_DIR/build/LiveSubtitle-macOS-arm64.dmg}"
VOLUME_NAME="${VOLUME_NAME:-LiveSubtitle}"

if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: App bundle not found at $APP_PATH" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT_DMG")"
rm -f "$OUT_DMG"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

BG_1X="$TMP_DIR/bg_1x.png"
BG_2X="$TMP_DIR/bg_2x.png"
BG_TIFF="$TMP_DIR/background.tiff"

echo "[build_dmg] Rendering Retina DMG installer background..."
swift - "$BG_1X" "$BG_2X" <<'SWIFT'
import AppKit
import Foundation

let args = CommandLine.arguments
let out1x = args[1]
let out2x = args[2]

func render(scale: CGFloat, to path: String) {
    let logicalW: CGFloat = 600
    let logicalH: CGFloat = 400
    let pxW = Int(logicalW * scale)
    let pxH = Int(logicalH * scale)

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to create bitmap rep")
    }
    rep.size = NSSize(width: logicalW, height: logicalH)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Soft Apple-style light gradient background
    let bgGradient = NSGradient(
        starting: NSColor(calibratedRed: 0.975, green: 0.980, blue: 0.990, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.925, green: 0.935, blue: 0.955, alpha: 1.0)
    )
    bgGradient?.draw(in: NSRect(x: 0, y: 0, width: logicalW, height: logicalH), angle: -90)

    // Subtle top title
    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
        .foregroundColor: NSColor(calibratedWhite: 0.18, alpha: 0.92),
    ]
    let title = "实时字幕 · LiveSubtitle" as NSString
    let titleSize = title.size(withAttributes: titleAttrs)
    title.draw(
        at: NSPoint(x: (logicalW - titleSize.width) / 2, y: logicalH - 52),
        withAttributes: titleAttrs
    )

    // Subtle dashed drop zone around Applications icon on the right (Finder y=190 from top -> y=210 from bottom)
    let dropRect = NSRect(x: 435 - 70, y: 400 - 190 - 66, width: 140, height: 140)
    let dropPath = NSBezierPath(roundedRect: dropRect, xRadius: 24, yRadius: 24)
    let dash: [CGFloat] = [6, 5]
    dropPath.setLineDash(dash, count: 2, phase: 0)
    dropPath.lineWidth = 1.6
    NSColor(calibratedRed: 0.25, green: 0.45, blue: 0.85, alpha: 0.28).setStroke()
    dropPath.stroke()

    // Clean sleek arrow in the middle pointing left -> right
    let arrowY: CGFloat = 400 - 190 + 4
    let arrowStartX: CGFloat = 252
    let arrowEndX: CGFloat = 342
    let arrowColor = NSColor(calibratedRed: 0.24, green: 0.46, blue: 0.86, alpha: 0.72)

    let shaft = NSBezierPath()
    shaft.move(to: NSPoint(x: arrowStartX, y: arrowY))
    shaft.line(to: NSPoint(x: arrowEndX - 4, y: arrowY))
    shaft.lineWidth = 3.2
    shaft.lineCapStyle = .round
    arrowColor.setStroke()
    shaft.stroke()

    let head = NSBezierPath()
    head.move(to: NSPoint(x: arrowEndX - 16, y: arrowY + 12))
    head.line(to: NSPoint(x: arrowEndX, y: arrowY))
    head.line(to: NSPoint(x: arrowEndX - 16, y: arrowY - 12))
    head.lineWidth = 3.2
    head.lineCapStyle = .round
    head.lineJoinStyle = .round
    arrowColor.setStroke()
    head.stroke()

    // Bilingual bottom hint
    let hintAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
        .foregroundColor: NSColor(calibratedWhite: 0.36, alpha: 0.90),
    ]
    let hint = "将 LiveSubtitle 拖入 Applications 即可安装  ·  Drag to Applications" as NSString
    let hintSize = hint.size(withAttributes: hintAttrs)
    hint.draw(
        at: NSPoint(x: (logicalW - hintSize.width) / 2, y: 34),
        withAttributes: hintAttrs
    )

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    try! png.write(to: URL(fileURLWithPath: path))
}

render(scale: 1.0, to: out1x)
render(scale: 2.0, to: out2x)
SWIFT

tiffutil -cathidpicheck "$BG_1X" "$BG_2X" -out "$BG_TIFF"

ICON_ARG=()
if [[ -f "$APP_PATH/Contents/Resources/AppIcon.icns" ]]; then
  ICON_ARG=(-D "icon=$APP_PATH/Contents/Resources/AppIcon.icns")
fi

echo "[build_dmg] Building compressed DMG ($OUT_DMG) via dmgbuild..."
uvx --from dmgbuild dmgbuild \
  -s "$SCRIPT_DIR/dmg_settings.py" \
  -D "app=$APP_PATH" \
  -D "background=$BG_TIFF" \
  "${ICON_ARG[@]}" \
  "$VOLUME_NAME" \
  "$OUT_DMG"

ls -lh "$OUT_DMG"
echo "[build_dmg] Done: $OUT_DMG"
