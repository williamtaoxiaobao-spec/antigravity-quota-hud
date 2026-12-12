# 四侠协同中枢（Antigravity × Codex × Gemini × DeepSeek）

一套跨平台（**macOS 原生 SwiftUI 浮窗 + Windows 零依赖桌面浮窗**）的多 AI 协同指挥台与 MCP 桥接套件，支持 **左四侠竖排（枪·剑·刀·流星锤） + 右实时协作对话 + 底部直接输入指令派单（`@四侠联动` 接力）**。

![四侠协同中枢预览](assets/preview.png)

## 仓库内容

- `QuotaHUD.swift` / `install.sh`：macOS 原生悬浮窗口（SwiftUI + AppKit，零外部依赖）
- `windows/hud-server.mjs` / `windows/index.html` / `windows/install-windows.ps1`：Windows 10/11 零依赖桌面浮窗与一键 PowerShell 安装脚本
- `mcp-servers/`：跨平台 Node.js MCP 桥接与遥测
  - `codex-bridge/codex-mcp-bridge.mjs`（Codex · 太极剑）
  - `deepseek-bridge/deepseek-mcp-bridge.mjs`（DeepSeek · 流星锤）
  - `gemini-bridge/gemini-dispatch.mjs`（Gemini · 八卦刀）
- `skills/`：Antigravity 协同技能规范（`codex-collab`、`gemini-collab`、`deepseek-collab`）

---

## Windows 一键部署（推荐）

前置条件：已安装 [Node.js 18+](https://nodejs.org/) 和 Git（如需 Codex 联动，额外安装 `npm i -g @openai/codex` 并运行 `codex login`）。

在 **PowerShell** 中执行：

```powershell
git clone https://github.com/williamtaoxiaobao-spec/antigravity-quota-hud.git
cd antigravity-quota-hud
powershell -ExecutionPolicy Bypass -File .\windows\install-windows.ps1
```

安装脚本会自动完成：
1. 复制 `mcp-servers` 和 `skills` 到 `%USERPROFILE%\.gemini\config\`；
2. 自动生成 Windows 路径版 `%USERPROFILE%\.gemini\config\mcp_config.json`；
3. 引导填入你的 `DEEPSEEK_API_KEY`（保存在本地 `.env`，不会上传 Git）；
4. 在桌面生成 **「四侠协同中枢」** 快捷方式并自动以独立桌面窗启动（支持四边拖拽缩放、中文输入法回车派单与 `@四侠联动` 接力）。

---

## macOS 一键部署

```bash
git clone https://github.com/williamtaoxiaobao-spec/antigravity-quota-hud.git
cd antigravity-quota-hud
./install.sh
```

如需配置 DeepSeek API Key，在 `~/.gemini/config/mcp-servers/deepseek-bridge/.env` 中写入：

```env
DEEPSEEK_API_KEY=你的密钥
```
