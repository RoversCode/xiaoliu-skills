# Neon + Codex Collaboration (`neon-codex-workflow`)

[返回仓库目录](../../README.md)

一个适用于 **Google Antigravity** 的多模型分级协作插件：由主控（默认 Gemini 4 Neon）统筹全局、验收与裁决，Codex（默认 `gpt-6.1-sol` + `ultra`）负责独立方案对撞、成块后端模块实现与交付前只读逻辑审查；当 Codex 不可用时，只读审查与方案对撞自动降级至 Antigravity 内置 **`Gemini 4 Carbon (High)`**（严格只读权限 + 终端沙箱），确保审查闭环不中断。

## 核心能力

- **T0–T3 自动任务定级**：纯问答与纯文字创作直出不加戏（T0）；小修小改直接做但交付前必过逻辑审查（T1）；接口定死的成块后端可优先派给 Codex 实现（T2）；0→1 / 架构级重构先做无锚定双方案独立对撞（T3）。
- **严格沙箱封装脚本**：通过 `scripts/codex-review.sh`（`read-only`）与 `scripts/codex-worker.sh`（`workspace-write`）统一调用，避免直接裸调无沙箱命令，并支持跨轮次 `--resume` 复审。
- **无痛自动降级**：`codex-review.sh` 默认 `--backend auto`，遇到 `codex` 缺失、网络/鉴权/限流异常或空回复时，自动切换至只读隔离的 `agy`（`gemini-4-carbon-high`）并内置防递归熔断（`NEON_CODEX_AGY_FALLBACK=1`）。
- **无轮次熔断的审查闭环**：发现真实 P0/P1 阻断问题则持续修复、重测、复审直至 `NO_ISSUES`；确认属误报或过度审查时不盲改，凭源码证据反驳。
- **文字类工作禁写仅评**：文章、Prompt、文案与说明文档由主控独立执笔，禁止交由外部模型代写或直接改稿。

## 安装

### 方式一：Antigravity CLI 一键安装（推荐）

```bash
agy plugin install https://github.com/RoversCode/xiaoliu-skills/tree/main/plugins/neon-codex-workflow
```

安装后会自动同步至 Antigravity App 的 **Customizations > Installed** 与 Antigravity CLI。

### 方式二：克隆到本地安装或项目级共享

```bash
git clone https://github.com/RoversCode/xiaoliu-skills.git
agy plugin install ./xiaoliu-skills/plugins/neon-codex-workflow
```

若仅希望在单个代码仓库内生效，可将 `plugins/neon-codex-workflow` 复制到目标项目的 `.agents/plugins/neon-codex-workflow/`。

## 前置要求

- **运行环境**：macOS、Linux 或 Windows WSL / Git Bash（辅助脚本为 Bash，不支持无 Bash 环境的原生 CMD/PowerShell）；仅适用于本地 Antigravity App / CLI / IDE 会话，不支持云端 Remote Agents。
- **CLI 工具**：
  - [Antigravity CLI (`agy`)](https://antigravity.google/docs/getting-started)：用于插件管理及只读降级审查。
  - Codex CLI (`codex`)：用于主路径的方案对撞、T2 后端派活与代码审查；未安装或不可用时，审查流程仍会自动降级到 `agy`。
  - `jq` 或 `python3`（任一即可）：用于解析 CLI 的 JSON 流输出。

## 常用环境变量配置

如果你的账号模型权限或偏好不同，可通过环境变量或脚本参数覆盖默认配置：

| 变量 | 默认值 | 说明 |
|---|---|---|
| `CODEX_MODEL` | `gpt-6.1-sol` | Codex 默认模型（也可用 `--model` 覆盖） |
| `CODEX_EFFORT` | `ultra` | Codex 推理强度（也可用 `--effort` 覆盖） |
| `NEON_REVIEW_BACKEND` | `auto` | `codex-review.sh` 默认后端：`auto`、`codex` 或 `agy` |
| `AGY_REVIEW_MODEL` | `gemini-4-carbon-high` | 降级只读审查模型（也可用 `--fallback-model` 覆盖） |
| `AGY_REVIEW_EFFORT` | `high` | 降级只读审查思考强度（也可用 `--fallback-effort` 覆盖） |
| `AGY_REVIEW_TIMEOUT` | `0s` | 降级调用 `agy` 的超时设置（Go duration 格式，如 `5m`） |

## 启用与停用

启用本插件后，`rules/AGENTS.md` 会作为常驻规则生效。如果某些项目或阶段不需要强制审查闭环，可随时临时关闭：

```bash
agy plugin disable neon-codex-workflow
agy plugin enable neon-codex-workflow
```

也可以在 Antigravity App 的 **Customizations > Installed** 中直接开关。

## 插件结构

```text
plugins/neon-codex-workflow/
├── plugin.json
├── README.md
├── assets/
│   └── logo.svg
├── rules/
│   └── AGENTS.md
└── skills/
    └── neon-codex-collab/
        ├── SKILL.md
        └── scripts/
            ├── _codex-run.sh
            ├── codex-review.sh
            └── codex-worker.sh
```

## 本地校验

```bash
agy plugin validate --strict plugins/neon-codex-workflow
bash -n plugins/neon-codex-workflow/skills/neon-codex-collab/scripts/*.sh
```
