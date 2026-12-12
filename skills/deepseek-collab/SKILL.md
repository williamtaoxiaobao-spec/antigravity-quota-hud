---
name: deepseek-collab
description: 与 DeepSeek（MCP 深度推理/对话/审查 及 本机 DeepSeek Harness.app）协同工作，实时同步流星锤招式与对话记录到四侠悬浮窗。当用户要求调用 DeepSeek 推理、算法分析、中文润色或四侠联动时启用。
---

# Antigravity × DeepSeek 协同技能（流星锤联动）

- 深度逻辑推理 / 数学算法：`deepseek_reason`（招式：**星陨破阵**）
- 高效对话 / 文案 / 代码：`deepseek_chat`（招式：**流星赶月**）
- 交叉批判性审查：`deepseek_review`（招式：**回马流星**）

密钥配置位置：`~/.gemini/config/mcp-servers/deepseek-bridge/.env`（写入 `DEEPSEEK_API_KEY=你的密钥` 即可生效）。
所有派单与回传会自动写入 `~/.gemini/config/mcp-servers/collab_feed.jsonl`，并在四侠悬浮窗下方实时以对话气泡呈现。
