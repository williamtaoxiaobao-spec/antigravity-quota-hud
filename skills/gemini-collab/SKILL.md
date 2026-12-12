---
name: gemini-collab
description: 与本机 Gemini 桌面端或 Gemini API 协同工作，并实时同步八卦刀招式状态到右上角悬浮仪表盘（AntigravityQuotaHUD）。当用户要求调用 Gemini 协同研究、多模态分析、生图或与 Antigravity/Codex 三侠联动时启用。
---

# Antigravity × Gemini 协同技能（八卦刀联动）

当 Antigravity 需要把深度研究、多模态理解、生图/视频或长文本分析派单给 Gemini 时，通过本机遥测桥接脚本实时驱动右上角 HUD 的 **Gemini 八卦刀** 丝滑入场：

```bash
node ~/.gemini/config/mcp-servers/gemini-bridge/gemini-dispatch.mjs run \
  --move "星月双斩" \
  --summary "任务简述" -- <实际执行的 gemini-api 或命令>
```

## 招式与任务对应
- **缠头裹脑**：深度研究 / 综合推演
- **顺水推舟**：快速问答 / 长文总结
- **星月双斩**：多模态生图 / 视频 / 创意生成
- **转身截刀**：交叉核验 / 事实查证

若仅需唤起本机 `/Applications/Gemini.app` 交互，HUD 也会自动通过前台窗口与进程活跃度感知并让 Gemini 丝滑入场。
