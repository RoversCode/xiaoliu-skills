---
name: neon-codex-collab
description: >-
  Use when executing T1/T2/T3 development tasks under the Neon + Codex workflow:
  independent dual-plan comparison (T3), delegating well-bounded backend modules
  to Codex (T2), or running the mandatory pre-delivery logic review and
  iterative fix loop (T1/T2/T3) with Codex (gpt-6.1-sol ultra) and automatic
  read-only fallback to Antigravity Gemini 4 Carbon (High) when Codex is unavailable.
---

# Neon + Codex 分级协作 SOP（含 Carbon High 自动降级）

本 Skill 定义主控（Gemini 4 Neon）与 Codex（默认 `gpt-6.1-sol` + `ultra`）在 **T1 / T2 / T3** 任务中的标准协作流程，不依赖 Orca，在任意 Antigravity 入口均可直接运行。

当 Codex 不可用时，只读审查与独立方案对撞脚本会自动降级至 **Antigravity 内置 `Gemini 4 Carbon (High)`**（`agy --model gemini-4-carbon-high --effort high`，严格只读沙箱），保证审查闭环永不中断。

## 封装脚本（严禁直接裸调无沙箱 `codex exec`）

脚本位于本 Skill 目录下的 `scripts/` 目录（即与本 `SKILL.md` 同级的 `scripts/`；通过 `agy plugin install` 全局安装时默认位于 `~/.gemini/config/plugins/neon-codex-workflow/skills/neon-codex-collab/scripts/`，项目级安装时位于对应 `.agents/plugins/...` 下）：

- **只读审查 / 独立方案挑刺**（Codex `--sandbox read-only`；不可用时自动降级至 `agy` `gemini-4-carbon-high` 严格只读权限 + 沙箱，绝不改代码）：
  `scripts/codex-review.sh`
- **成块后端实现派活**（仅 Codex `--sandbox workspace-write`，限制在工作区内；不自动降级到 `agy`）：
  `scripts/codex-worker.sh`

统一用法（多行提示词**先写临时文件**再传 `--prompt-file`，避免 shell 转义与 heredoc 卡死）：

```bash
# 首次发起（review 默认 --backend auto：优先 Codex，不可用自动降级 Carbon High）
<SCRIPT> --cd <REPO_DIR> --prompt-file <PROMPT_FILE>

# 复用同一会话继续复审或追加要求（自动识别 Codex ID 或 agy:<id>）
<SCRIPT> --cd <REPO_DIR> --resume <SESSION_ID> --prompt-file <FOLLOWUP_FILE>

# 若已确认 Codex 当前不可用，review 可直接指定 --backend agy 省去失败等待
codex-review.sh --cd <REPO_DIR> --backend agy --prompt-file <PROMPT_FILE>
```

### 降级与会话路由规则（`codex-review.sh`）

1. **后端参数**：`--backend <auto|codex|agy>`（`codex-review.sh` 默认 `auto`，也可用环境变量 `NEON_REVIEW_BACKEND` 覆写；`codex-worker.sh` 固定仅支持 `codex`）。
2. **自动触发降级的条件（`auto` 模式下）**：`codex` CLI 缺失、`codex exec` 返回非零退出码（网络/鉴权/限流/服务端报错/超时等），或退出 0 但返回空白内容。参数错误（如 `--prompt-file` 不存在）不会触发降级，而是立即报错。
3. **Carbon High 只读隔离**：降级到 `agy` 时固定使用 `--model gemini-4-carbon-high --effort high`（可用 `--fallback-model` / `--fallback-effort` 覆写），配合临时只读 `--settings`（`agentMode=""`、`toolPermission="request-review"`、`enableTerminalSandbox=true`、`permissions.deny` 禁写文件/联网/MCP/递归调用 `codex`/`agy`，仅放行只读文件查看与只读 `git` 查询命令）及环境变量 `NEON_CODEX_AGY_FALLBACK=1` 递归熔断。
4. **输出头部字段**：脚本在 `---` 分隔线前输出元数据，便于主控明确记录审查后端：
   - 走 Codex：`BACKEND=codex`、`MODEL=gpt-6.1-sol`、`EFFORT=ultra`、`SESSION_ID=<thread_id>`
   - 走 Carbon High：`BACKEND=agy`、`MODEL=gemini-4-carbon-high`、`EFFORT=high`、`SESSION_ID=agy:<conversation_id>`；若是自动降级还会输出 `FALLBACK_REASON=<原因>`；若续接 Codex 会话时 Codex 掉线并新建 Carbon High 会话，会额外输出 `RESUME_FALLBACK=fresh`。
5. **跨轮次 `--resume` 行为**：
   - `SESSION_ID=agy:<id>`：后续复审直接路由至 `agy --conversation <id>` 续接同一会话（复用上下文与缓存），不再探测 Codex。
   - Codex `<id>`（裸 ID 或 `codex:<id>`）：`--backend auto` 下默认继续尝试 `codex exec resume <id>`；若复审中途 Codex 掉线，或主控显式切换 `--backend agy` / `NEON_REVIEW_BACKEND=agy`，`codex-review.sh` 均不会把 Codex ID 误传给 `agy`，而是自动开启新的 Carbon High 只读会话（输出 `RESUME_FALLBACK=fresh`），提示其直接结合最新 `git diff` 与上轮问题处置清单逐条核验，并返回新的 `SESSION_ID=agy:<new_id>` 供后续轮次续接。

首次派活若需隔离工作区，可向 `codex-worker.sh` 追加 `--worktree`（`--worktree` 不可与 `--resume` 同时使用）。

---

## 流程 A：T3 大方案双方案对撞（仅 0→1 / 架构重构 / 重大取舍）

1. **并行独立出方案（防锚定）**
   - 主控自己先基于代码与现状构思方案；
   - 同时调用 `codex-review.sh` 让独立审查后端（优先 Codex；不可用时自动降级为 Antigravity `Gemini 4 Carbon (High)`）独立出一份方案。**只给审查后端用户的原始需求与客观背景（项目路径、关键文件或约束），绝不附带主控自己的草稿、结论或倾向**。
   - 要求其基于真实源码核对现状，明确标出哪些是代码事实、哪些是风险或前置约束。
2. **主控核实与合并**
   - 对照源码核实第二方案中的每一条关键判断（排除误读）；
   - 合成一份方案呈交用户拍板，固定包含 4 块（标明第二方案来源为 Codex 或降级后的 Carbon High）：
     1. **共识部分**：双方一致的方案主干；
     2. **采纳外部/独立方案的点**：具体条目与采纳理由；
     3. **未采纳的点**：具体条目与不采纳的事实/代码理由；
     4. **待拍板分歧**：双方各有道理、影响方向或取舍的决策点。
3. **用户拍板后再实施**：拆分为 T1（前端/文案/交互/胶水由主控完成）与 T2（成块后端优先派给 Codex；若 Codex 不可用，由主控直接实现），交付前均走流程 C 只读逻辑审查。

---

## 流程 B：T2 成块后端派活（接口定死、与页面无关的模块）

### 派活边界
- **适合派给 Codex**：接口边界清晰、成块的后端业务逻辑、算法、状态机、并发调度、数据处理、性能优化。
- **主控自己做（不派）**：任何写文章、写 Prompt、写文案/脚本/说明文档等文字类写作（**严禁让 Codex 或其他模型参与实际写作或直接改稿**）、几十行内的小改动、修审查发现的问题、前端/视觉/文案/交互、需要与页面来回磨接口的功能、装依赖、联网测试、`git commit` / `git push`。
- **Codex 不可用时的 T2 处理**：`codex-worker.sh` 不自动降级到 `agy`。若调用 `codex-worker.sh` 因 Codex 不可用而失败，主控（Neon）直接按既定接口契约与验收标准亲自实现并跑通测试，然后**必须进入流程 C**，由 `codex-review.sh`（自动降级为 Antigravity `Gemini 4 Carbon (High)`）做独立的交付前逻辑审查。

### 派活单模板（写入 `<brief.md>` 传给 `codex-worker.sh`）

```markdown
# 后端实现任务单

## 1. 目标与背景
<简洁说明业务目标与上下文>

## 2. 已定死的接口契约与约束
- <输入/输出、函数签名、协议格式、兼容性要求>

## 3. 允许修改范围与同类同步点
- 允许修改：<目录或文件列表>
- 需保持一致的同类位置：<已用 git grep 查出的关联文件/配置/测试>

## 4. 禁止事项
- 不得执行 git commit / git push；不得安装全局依赖；不得修改范围外无关代码。
- 不得顺手新增需求之外的功能开关、双写兼容层或过度防御抽象。

## 5. 验收标准与自测命令
- <功能边界条件与预期行为>
- 本地验证命令：<pytest / go test / npm test 等>

## 6. 回执要求
完成后简要汇报：改动文件清单、关键逻辑说明、实跑测试结果、若发现接口或上下文缺口请明确指出。
```

### 主控验收（Codex 交回后必做）
1. 亲自检查 `git status` 和完整 `git diff`，绝不只看回执总结；
2. 用 `git grep` 复查同类入口、配置、测试、文档是否改全；
3. 主控亲自跑测试与关键验证命令；
4. 若有遗漏或偏差：小问题主控直接修；成块返工用 `codex-worker.sh --resume <SESSION_ID>` 精准指出偏差继续修；
5. 若本轮属于混合改动（主控与 Codex 均改了代码）、主控接手实现了 T2 模块，或涉及高风险核心逻辑，进入流程 C 再过一轮只读逻辑审查。

---

## 流程 C：交付前逻辑审查闭环（T1 / T2 / T3 必走，无轮次熔断）

### 触发时机
在**本轮全部代码修改完成 + 主控本地基础测试/检查跑通之后**、向用户宣称完成之前执行。**严禁因 Codex 不可用而跳过本流程**——调用 `codex-review.sh` 即可在 Codex 故障时自动降级到 Antigravity `Gemini 4 Carbon (High)`。

### 首次审查提示词模板（写入 `<review.md>` 传给 `codex-review.sh`）

```markdown
# 代码逻辑审查请求

## 改动意图与背景
<简述本次改了什么、解决什么问题、前置假设/约束>

## 待审范围
- 请直接基于当前工作区查看 `git diff`（或指定 commit 范围/文件列表：<列出关键文件>），并结合相关调用链源码核对上下文。

## 审查标准（严格执行，禁止过度审查）
只报告以下两类**阻断级问题**：
1. **P0（明确逻辑 Bug / 契约破坏）**：在当前真实调用链和输入边界下必然或高频出错、崩溃、死锁、丢数据、越权、破坏接口契约或兼容性。
2. **P1（现实可触发的逻辑隐患）**：边界条件遗漏、资源泄漏、并发竞态、异常路径回滚不完整、同类入口漏改导致状态不一致等**在当前架构下切实可能发生**的问题。

**明确禁止报告（一律忽略）**：
- 代码风格、命名、注释、格式、重构洁癖；
- “未来可能会扩展”的假设性需求或过度封装建议；
- 当前系统前置条件已保证**不会发生**的理论极端凑巧场景；
- 与本次改动无关的历史代码债。

**输出硬要求**：
- 每条问题必须给出：`[P0/P1] 文件:行号` + **在当前代码中的具体触发路径/反例** + 影响与最小修复方向；写不出具体怎么触发的不要报。
- 若不存在 P0/P1 问题，**只输出 `NO_ISSUES`**，不要为了显得认真硬凑意见。
```

### 主控把控、修复与复审闭环（严格无熔断）

1. **逐条核实（严禁盲改）**
   - 若审查方（Codex 或降级后的 Carbon High）返回 `NO_ISSUES` → 审查通过，直接进入交付汇报。
   - 若审查方报出条目，主控必须打开对应源码逐条核验：
     - **确认属实（真 Bug / 真隐患）**：立即修复；能写成单元测试/断言/类型检查拦住的，在同一次修改里补上；重跑全部相关测试确认通过。
     - **确认不属实（误报 / 过度审查 / 前置条件已拦住不会发生）**：**绝不盲改代码**，整理明确的文件路径、行号与源码事实反驳理由。
2. **复用原会话复审**
   使用 `codex-review.sh --cd <REPO_DIR> --resume <SESSION_ID> --prompt-file <re_review.md>`（无论 `<SESSION_ID>` 是 Codex ID 还是 `agy:<id>` 均原样传入），内容保持自包含以便必要时 `RESUME_FALLBACK=fresh` 也能无损核验：

   ```markdown
   # 复审请求（第 N 轮）

   ## 上轮问题处置清单
   1. [已修复] <原问题摘要与涉及文件> → 修复位置与改动说明；测试结果：<通过的命令>
   2. [反驳/不修改] <原问题摘要与涉及文件> → 源码证据（文件:行号）说明为何在当前系统前置条件下不会发生或属于误报，请核实后撤销。

   ## 复审范围约束
   - 请直接查看当前工作区最新 `git diff` 与相关代码。
   - **只核验**：(1) 上轮已修条目是否真正闭环；(2) 反驳理由是否成立；(3) 本轮修复本身是否引入新的 P0/P1 逻辑 Bug。
   - 不要对未改动区域重新发散或提出风格/假设性建议。
   - 若所有阻断问题均已闭环且无新引入的 P0/P1，请只输出 `NO_ISSUES`。
   ```

3. **收敛原则（无固定轮次上限）**
   - **只要审查方仍指出问题且主控核实属实，就持续执行“修复 → 重测 → 复审”循环，不设轮次熔断，直至审查方输出 `NO_ISSUES`**。
   - **唯一例外（误报僵局）**：当所有主控核实属实的问题均已修复闭环，仅剩审查方反复坚持某条主控经源码核实确认为误报/过度审查/不可能发生的条目且带证据反驳后仍拒绝撤销时，**不盲改代码**，将该争议点与双方源码证据如实呈交用户裁决。

---

## 流程 D：文字类工作约束（写文章 / 写 Prompt / 写文案与文档）

- **硬禁令**：任何写文章、写 Prompt、写文案、写稿件或说明类文字工作，**一律由主控独立执笔与改稿，严禁调用 `codex-worker.sh` 或让外部模型起草、代写、直接改写正文**。
- **适度征求意见（可选，按需触发）**：仅在需要核对硬核技术事实、检查复杂 Prompt 的逻辑漏洞/歧义边界，或需要第二视角挑结构硬伤时，可通过只读脚本 `codex-review.sh`（Codex 不可用时自动降级 Carbon High）征求简短意见；提示词里必须明确约束：
  - **只给要点式意见**（事实错误、逻辑漏洞、边界遗漏、结构硬伤）；
  - **禁止重写正文、禁止逐句改写文风或措辞**；
  - 没有实质逻辑/事实问题直接回复 `NO_ISSUES`。
- **裁决权归主控**：审查意见仅作参考，由主控自行判断采纳与否并亲自改稿，不走代码修改的强制多轮复审流程。

---

## 交付汇报要求

向用户汇报时保持简洁清晰：
1. 本次改动了什么、解决了什么（必要时简述定级 T1/T2/T3）；
2. 本地实测与验证结果；
3. 逻辑审查摘要：明确说明**实际审查后端**（`Codex (gpt-6.1-sol ultra)` 或 `自动降级至 Antigravity Gemini 4 Carbon (High)` 及触发原因）、共复审几轮、拦住了哪些真实 Bug/隐患并已修复，如有反驳撤销的过度审查也一句话交代。
