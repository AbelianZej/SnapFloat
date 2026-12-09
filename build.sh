#!/usr/bin/env bash
# 把 SnapFloat 编译成可双击运行的 .app（ad-hoc 签名，本机自用）。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$ROOT/Sources/SnapFloat"
APP="$ROOT/SnapFloat.app"
BIN="$APP/Contents/MacOS/SnapFloat"

echo "==> 清理旧产物"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译（-O）"
# shellcheck disable=SC2046
swiftc -O -o "$BIN" \
  $(find "$SRC" -maxdepth 1 -name '*.swift' | sort) \
  -framework AppKit \
  -framework Carbon \
  -framework CoreGraphics \
  -framework ImageIO \
  -framework UniformTypeIdentifiers

echo "==> 写 Info.plist"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>SnapFloat</string>
  <key>CFBundleDisplayName</key><string>SnapFloat 截图浮窗</string>
  <key>CFBundleIdentifier</key><string>com.abelianzej.snapfloat</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleExecutable</key><string>SnapFloat</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>本机自用截图浮窗工具</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc 签名"
codesign --force --deep --sign - "$APP" 2>&1 || echo "(签名失败，仍可直接运行)"

echo "==> 完成: $APP"
echo "    启动: ./run.sh start"
