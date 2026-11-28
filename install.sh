#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$HOME/Applications/AntigravityQuotaHUD.app"
PLIST_LABEL="com.antigravity.quota-hud"
PLIST_PATH="$HOME/Library/LaunchAgents/${PLIST_LABEL}.plist"

echo "🔨 正在编译原生 macOS 右上角模型余量仪表盘 (零外部依赖)..."
mkdir -p "$APP_DIR/Contents/MacOS"

cat > "$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>AntigravityQuotaHUD</string>
  <key>CFBundleIdentifier</key>
  <string>${PLIST_LABEL}</string>
  <key>CFBundleName</key>
  <string>AntigravityQuotaHUD</string>
  <key>CFBundleDisplayName</key>
  <string>AntigravityQuotaHUD</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.1.0</string>
  <key>CFBundleVersion</key>
  <string>2</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

swiftc -O -swift-version 5 "$ROOT_DIR/QuotaHUD.swift" -o "$APP_DIR/Contents/MacOS/AntigravityQuotaHUD"
codesign --force --deep --sign - "$APP_DIR"

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${PLIST_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>${APP_DIR}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
  <key>ProcessType</key>
  <string>Interactive</string>
</dict>
</plist>
EOF

pkill -x AntigravityQuotaHUD 2>/dev/null || true
sleep 0.3
open -a "$APP_DIR"

echo "✅ 安装完成！已通过 macOS LaunchServices 正式注册并启动右上角悬浮仪表盘。"
