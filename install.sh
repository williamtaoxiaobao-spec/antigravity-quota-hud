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
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

swiftc -O -swift-version 5 "$ROOT_DIR/QuotaHUD.swift" -o "$APP_DIR/Contents/MacOS/AntigravityQuotaHUD"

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
    <string>${APP_DIR}/Contents/MacOS/AntigravityQuotaHUD</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
  <key>ProcessType</key>
  <string>Interactive</string>
  <key>StandardOutPath</key>
  <string>${HOME}/Library/Logs/antigravity-quota-hud.log</string>
  <key>StandardErrorPath</key>
  <string>${HOME}/Library/Logs/antigravity-quota-hud.log</string>
</dict>
</plist>
EOF

pkill -x AntigravityQuotaHUD 2>/dev/null || true
launchctl bootout "gui/$(id -u)/${PLIST_LABEL}" 2>/dev/null || true
if ! launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH" 2>/dev/null; then
  nohup "$APP_DIR/Contents/MacOS/AntigravityQuotaHUD" >/dev/null 2>&1 &
fi

echo "✅ 安装完成！右上角悬浮仪表盘与系统菜单栏 (⚡) 已启动，并已配置开机登录自启。"
