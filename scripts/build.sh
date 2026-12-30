#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

APP_NAME="Sieve"
BUNDLE_ID="io.github.akeno-yoino-myojo.sieve"
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-Sieve Local Dev}"
INSTALL_TO_APPLICATIONS=1

for arg in "$@"; do
  case "$arg" in
    --no-install)
      INSTALL_TO_APPLICATIONS=0
      ;;
    --version=*)
      APP_VERSION="${arg#*=}"
      ;;
  esac
done

echo "==> Building ${APP_NAME} v${APP_VERSION} (Release, arm64)..."
cd "$PROJECT_ROOT"

# On CommandLineTools-only setups where the latest SDK references SwiftUIMacros.StateMacro
# without shipping libSwiftUIMacros.dylib, automatically fall back to an older installed SDK.
if [ -z "${SDKROOT:-}" ]; then
  DEFAULT_SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
  SWIFTUI_IF="${DEFAULT_SDK}/System/Library/Frameworks/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/arm64e-apple-macos.swiftinterface"
  if [ -f "$SWIFTUI_IF" ] && grep -q 'type: "StateMacro"' "$SWIFTUI_IF" 2>/dev/null; then
    for candidate in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX15.2.sdk; do
      if [ -d "$candidate" ]; then
        export SDKROOT="$candidate"
        echo "    NOTE: Using compatible SDKROOT=${SDKROOT}"
        break
      fi
    done
  fi
fi

swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BINARY_PATH="${BIN_DIR}/${APP_NAME}"
RESOURCE_BUNDLE_PATH="${BIN_DIR}/${APP_NAME}_${APP_NAME}.bundle"

if [ ! -f "$BINARY_PATH" ]; then
  echo "ERROR: Built binary not found at: $BINARY_PATH" >&2
  exit 1
fi

OUTPUT_DIR="${PROJECT_ROOT}/build"
APP_BUNDLE="${OUTPUT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> Copying executable and resources..."
cp "$BINARY_PATH" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

if [ -d "$RESOURCE_BUNDLE_PATH" ]; then
  cp -R "$RESOURCE_BUNDLE_PATH" "${RESOURCES_DIR}/"
fi
if [ -f "${PROJECT_ROOT}/Sources/Sieve/Resources/block_page.html" ]; then
  cp "${PROJECT_ROOT}/Sources/Sieve/Resources/block_page.html" "${RESOURCES_DIR}/block_page.html"
fi

echo "==> Generating Info.plist..."
cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ja</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>ブラウザの現在のURLを確認し、制限ルールに一致するサイトをブロック画面へ切り替えるために使用します。</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

echo "==> Generating monochrome geometric AppIcon.icns..."
ICONSET_DIR="${OUTPUT_DIR}/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

ICON_GEN_SCRIPT="${OUTPUT_DIR}/generate_icon.swift"
cat > "$ICON_GEN_SCRIPT" <<'SWIFT_EOF'
import AppKit
import Foundation

let iconsetPath = CommandLine.arguments[1]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Clean white rounded square macOS icon plate
    let inset = s * 0.08
    let plateRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let platePath = NSBezierPath(roundedRect: plateRect, xRadius: s * 0.21, yRadius: s * 0.21)
    NSColor(calibratedWhite: 0.985, alpha: 1.0).setFill()
    platePath.fill()

    NSColor(calibratedWhite: 0.0, alpha: 0.08).setStroke()
    platePath.lineWidth = max(1.0, s * 0.012)
    platePath.stroke()

    // Minimalist geometric Sieve lines + dots
    let lineWidth = max(1.5, s * 0.052)
    let ink = NSColor(calibratedRed: 17/255, green: 24/255, blue: 39/255, alpha: 1.0)
    let accent = NSColor(calibratedRed: 11/255, green: 139/255, blue: 238/255, alpha: 1.0)

    func drawLine(yRatio: CGFloat, insetRatio: CGFloat) {
        let p = NSBezierPath()
        p.lineWidth = lineWidth
        p.lineCapStyle = .round
        let y = s * yRatio
        p.move(to: NSPoint(x: s * insetRatio, y: y))
        p.line(to: NSPoint(x: s * (1 - insetRatio), y: y))
        ink.setStroke()
        p.stroke()
    }

    func drawDot(xRatio: CGFloat, yRatio: CGFloat, color: NSColor) {
        let r = s * 0.058
        let rect = NSRect(x: s * xRatio - r, y: s * yRatio - r, width: r * 2, height: r * 2)
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
    }

    // Bottom-up coordinates
    drawLine(yRatio: 0.67, insetRatio: 0.24)
    drawLine(yRatio: 0.50, insetRatio: 0.30)
    drawLine(yRatio: 0.33, insetRatio: 0.37)

    drawDot(xRatio: 0.40, yRatio: 0.67, color: accent)
    drawDot(xRatio: 0.58, yRatio: 0.50, color: ink)
    drawDot(xRatio: 0.50, yRatio: 0.33, color: accent)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, size) in specs {
    if let data = renderIcon(size: size) {
        let url = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
        try? data.write(to: url)
    }
}
SWIFT_EOF

swift "$ICON_GEN_SCRIPT" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "${RESOURCES_DIR}/AppIcon.icns"
rm -rf "$ICONSET_DIR" "$ICON_GEN_SCRIPT"

echo "==> Code signing..."
if security find-identity -v -p codesigning 2>/dev/null | grep -F "\"${SIGNING_IDENTITY}\"" >/dev/null; then
  echo "    Signing with local identity: ${SIGNING_IDENTITY}"
  codesign --force --deep --options runtime --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"
else
  echo "    NOTE: Local signing certificate '${SIGNING_IDENTITY}' not found."
  echo "    To preserve macOS Accessibility/Automation permissions across rebuilds,"
  echo "    create a self-signed Code Signing certificate named '${SIGNING_IDENTITY}' in Keychain Access:"
  echo "      キーチェーンアクセス > 証明書アシスタント > 証明書を作成... (種類: コード署名)"
  echo "    Falling back to ad-hoc signature ('-')."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"
echo "==> Built and verified: ${APP_BUNDLE}"

if [ "$INSTALL_TO_APPLICATIONS" -eq 1 ]; then
  echo "==> Installing to /Applications/${APP_NAME}.app ..."
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "$APP_BUNDLE" "/Applications/${APP_NAME}.app"
  echo "==> Installed: /Applications/${APP_NAME}.app"
fi
