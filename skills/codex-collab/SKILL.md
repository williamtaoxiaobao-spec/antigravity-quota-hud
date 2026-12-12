---
name: codex-collab
description: 与本机 OpenAI Codex CLI 协同开发与交叉 Code Review。当用户要求调用 Codex 编写核心代码、重构、补单元测试、并行隔离开发（Git worktree）或对当前改动做第二视角代码审查时启用。
---

# Antigravity × Codex 协同开发工作流

本机已通过全局 MCP 服务器 `codex`（由 `~/.gemini/config/mcp-servers/codex-bridge/codex-mcp-bridge.mjs` 驱动）接入 OpenAI Codex CLI，提供 3 个工具：

1. **`codex_exec`**：在指定 `cwd` 非交互运行 Codex 完成编码、重构、调试或单测任务。
   - 纯分析/审计请传 `sandbox: "read-only"`；
   - 允许改代码请传 `sandbox: "workspace-write"`；
   - 如果 Antigravity 和 Codex 需要**并发**修改同一个 Git 仓库的不同模块，传 `worktree: true` 让 Codex 在独立隔离的 Git worktree 中工作，防止文件覆盖。
   - 返回结果顶部附带 `[Codex thread_id: ...]`，可用于多轮追问。
2. **`codex_reply`**：携带 `thread_id` 与反馈意见继续同一轮 Codex 会话。
3. **`codex_review`**：对指定 Git 仓库的未提交改动（`uncommitted: true`）、分支差异（`base`）或指定提交（`commit`）执行独立 Code Review。

## 推荐分工原则

- **Antigravity（主控台）**：需求拆解、架构设计、前端与桌面端 UI 视觉验收（内置浏览器/截图检查）、多模态素材处理、跨应用自动化（Gmail/Sheets/Notion）以及最终汇总验收。
- **Codex（代码轻骑兵）**：核心算法与后端模块实现、复杂重构、批量单元测试编写、以及独立第二视角 Code Review。
- **规则共享**：两方共同遵守项目根目录的 `AGENTS.md`，修改共享约束时只更新 `AGENTS.md` 即可同步生效。
