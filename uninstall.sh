#!/usr/bin/env bash
set -euo pipefail

PLIST_LABEL="com.antigravity.quota-hud"
PLIST_PATH="$HOME/Library/LaunchAgents/${PLIST_LABEL}.plist"
APP_DIR="$HOME/Applications/AntigravityQuotaHUD.app"

pkill -x AntigravityQuotaHUD 2>/dev/null || true
launchctl bootout "gui/$(id -u)/${PLIST_LABEL}" 2>/dev/null || true
rm -f "$PLIST_PATH"
rm -rf "$APP_DIR"

echo "✅ 已卸载 AntigravityQuotaHUD 并移除登录自启配置。"
