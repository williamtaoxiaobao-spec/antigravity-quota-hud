# Antigravity Quota HUD (macOS 右上角模型余量仪表盘)

一个原生、零外部依赖的 macOS 右上角毛玻璃悬浮仪表盘 + 系统菜单栏小组件，用于实时监控 **Google Antigravity** 各模型及共享额度池的剩余配额与重置倒计时。

![Antigravity Quota HUD Preview](assets/preview.png)

## ✨ 核心特性

- **100% 纯原生 Swift · 零外部依赖**：单文件 SwiftUI + AppKit 实现，无需 Node.js、无需 Python、无需 `npm install`，编译后体积仅约 110 KB。
- **免改盘 · 免调试端口 · 不破签名**：只读连接本机 `~/.gemini/antigravity/daemon/hub_*.json` 回环服务拉取实时配额，**不修改 `app.asar`**、不破坏 macOS `ElectronAsarIntegrity` 与官方代码签名，客户端自动更新后依然无缝可用。
- **双池圆环 + 全模型进度条**：
  - 顶部双圆环卡片直观显示 **Gemini 模型池** 与 **Claude / GPT 池** 的 **5 小时限额**、**7 天周额**及精确重置倒计时。
  - 逐一列出当前账号下全部模型系列（Gemini 4 Neon / Carbon / Argon / Hydrogen、Gemini 3.8 Flash、Claude Opus 5.5、Claude Sonnet 5.5、GPT-OSS 120B、Orchestrator 编排系列）的实时剩余百分比与三色预警条（绿 ≥60%、橙 25%–59%、红 <25%）。
- **三种显示形态自由切换**：
  1. **完整毛玻璃悬浮面板**：固定在屏幕右上角，支持按住空白处任意拖动位置，一键切换「单模型窗口 / 综合周池有效上限」。
  2. **右上角迷你双圆环胶囊**：点击面板右上角 `—` 即可折叠为紧凑胶囊，不遮挡代码编辑视野。
  3. **macOS 顶栏菜单栏常驻 (`⚡ G:xx% · C:xx%`)**：点击 `×` 可隐藏悬浮窗仅保留系统菜单栏读数；左键点菜单栏 `⚡` 随时呼出，右键打开快捷菜单。
- **隐私脱敏保护**：底部账号邮箱默认自动脱敏显示（点击邮箱可临时切换完整/脱敏），每 45 秒自动静默刷新。

## 🚀 一键安装与开机自启

系统要求：macOS 13+（已安装 Xcode Command Line Tools，即系统自带 `swiftc`）。

```bash
git clone https://github.com/williamtaoxiaobao-spec/antigravity-quota-hud.git antigravity-quota-hud
cd antigravity-quota-hud
chmod +x install.sh uninstall.sh
./install.sh
```

执行 `./install.sh` 会自动完成：
1. 编译原生应用包至 `~/Applications/AntigravityQuotaHUD.app`（`LSUIElement` 模式，不占用 Dock 程序坞图标）；
2. 写入 `~/Library/LaunchAgents/com.antigravity.quota-hud.plist` 配置登录自动启动；
3. 立即在屏幕右上角与系统菜单栏启动仪表盘。

## 🧹 一键卸载

```bash
./uninstall.sh
```

## 🙏 致谢

本地回环守护进程发现思路参考了开源项目 [antigravity-context-viewer](https://github.com/elviscjn-cjn/antigravity-context-viewer)。

## 📄 开源协议

[MIT License](LICENSE)
