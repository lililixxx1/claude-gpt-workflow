# Claude-GPT 工作流 Skills

[English](./README.md) | 中文

一个轻量级 Claude Code 工作流：Codex 负责执行，Claude 负责审核、编排、优化方案，并在需要时处理用户批准和权限授予。调研、计划、文档、实现、修复和评审都通过内置 wrapper 委托给 Codex。

## 推荐入口：`/codex-go`

大多数任务优先使用 `/codex-go`。你只需要描述目标，工作流会自动判断任务是调研、规划、文档、实现、评审、修复，还是完整功能闭环。

**核心原则：** Claude 是审核者和编排者，Codex 是唯一执行者。所有调研、规划、文档、实现、修复和评审轮次都委托给 Codex；Claude 负责验证结果、优化方案，并在计划批准、权限升级或 git 操作前询问用户。

**用法：**

```text
/codex-go Research how authentication works in this codebase
/codex-go Add a health check endpoint at /api/health
/codex-go Implement JWT authentication for all API endpoints
```

### 策略矩阵

`/codex-go` 会把用户请求映射为命名策略，然后统一通过 `ask_codex.sh` 调用 Codex。

| 策略 | 适用场景 | Codex 流程 | 门禁 |
|------|----------|------------|------|
| `quick-research` | 代码库调研、可行性、技术比较 | `researcher --read-only` | 无 |
| `codex-plan` | 计划或设计请求 | `planner`，必要时 fresh `reviewer` | 实现前用户批准 |
| `docs-update` | 纯文档修改 | `builder` 限定文档范围 | Claude 审核 |
| `guided-implement` | 小/中型实现 | 必要时 plan -> `builder` -> `reviewer` | M+ 先计划批准 |
| `fix-loop` | 已知 bug 或失败测试 | diagnose -> `builder` -> review/fix 循环 | Claude 批准最终结果 |
| `review-audit` | 代码或方案评审 | fresh `reviewer --read-only`，必要时交叉评审 | 只输出问题 |
| `full-cycle` | 大功能或范围不清 | research -> plan -> approval -> implement -> quality gates -> review | 代码变更前硬停 |

对于 M+ 复杂度且包含实现的工作流，`/codex-go` 会在计划阶段后硬停，获得用户明确批准后才让 Codex 执行代码变更。

## Skills

### 1. [codex-go](./codex-go/)
Codex-only 工作流的智能入口。它会分类请求、选择策略、为 M+ 任务创建状态、调用 Codex 各阶段，并由 Claude 评审结果。

**触发：** `/codex-go <description>`

### 2. [codex](./codex/)
将编码任务委托给 Codex CLI 执行。CodeX 是一个成本效益高、能力强的 coder — 非常适合批量重构、代码生成、多文件修改和多轮实现任务。

基于 [oil-oil/codex](https://github.com/oil-oil/codex)。

**用法：**
```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Your request"
```

### 3. [plan-review](./plan-review/)
通过 Codex 对技术方案进行评审并迭代优化。在实施前使用对抗式评审提升方案质量。

**触发：** `/plan-review <plan-file-path>`

### 4. [plan-execute](./plan-execute/)
通过委托 Codex 执行来实施最终方案。Claude 编排、Codex 编码、Claude 评审、Codex 修复 — 迭代直到质量达标。

**触发：** `/plan-execute <plan-file-path>`

> **补充说明**
>
> Claude 进入 `plan` 模式之后，计划文件默认存储在 `~/.claude` 下。你可以在 `~/.claude/settings.json` 中配置 `plan` 的存放目录；例如配置如下后，计划文件就会存放到当前项目的 `./plans` 目录中：
>
> ```json
> {
>   "env": {},
>   "plansDirectory": "./plans"
> }
> ```

## 安装

### 方式一：npx skills add（推荐）


```bash
npx skills add longranger2/claude-gpt-workflow
```

### 方式二：本地安装脚本

```bash
bash scripts/install.sh
```

脚本会复制 skills 和 hooks，然后提示你检查 Claude Code hook 配置。

### 方式三：手动安装

复制 skills 到你的 Claude Code skills 目录：
```bash
cp -r codex-go/ ~/.claude/skills/
cp -r plan-review/ ~/.claude/skills/
cp -r plan-execute/ ~/.claude/skills/
cp -r codex/ ~/.claude/skills/
```

## 任务系统

项目本地任务持久化，存放在 `.cgpt/tasks/` 下，适合跨多轮 Claude/Codex 保留状态的多阶段工作流。Codex skill 通过 `--task-id` 写入状态。完整 schema 和生命周期见 [docs/task-system.md](./docs/task-system.md)。

```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Implement the next batch" \
  --task-id my-task-id --role builder
```

## Hooks

仓库提供三个 Claude Code hook：

| Hook | 事件 | 作用 |
|------|------|------|
| `hooks/workflow-state.js` | `UserPromptSubmit` | 为当前活跃任务注入精简的 `<cgpt-state>` 面包屑。 |
| `hooks/session-start.js` | `SessionStart` | 在新会话或上下文压缩后，重新注入活跃任务、计划、最新评审和 Codex session id。 |
| `hooks/codex-context.js` | `PreToolUse` | 可选 hook，在调用 Codex wrapper 前注入活跃任务上下文。 |

将脚本复制到 Claude hooks 目录即可安装：

```bash
mkdir -p ~/.claude/hooks
cp hooks/workflow-state.js ~/.claude/hooks/
cp hooks/session-start.js ~/.claude/hooks/
cp hooks/codex-context.js ~/.claude/hooks/
chmod +x ~/.claude/hooks/workflow-state.js ~/.claude/hooks/session-start.js ~/.claude/hooks/codex-context.js
```

## 文档

- [架构说明](./docs/architecture.md)：说明 Claude/Codex 分工、任务生命周期、hooks 和权限门。
- [质量门](./docs/quality-gates.md)：定义 Codex 执行后的验证清单。
- [任务系统](./docs/task-system.md)：说明 `.cgpt/tasks/` 状态和 hook 集成。

## 工作流

```mermaid
%%{init: {'theme': 'base', 'themeVariables': { 'clusterBkg': 'transparent', 'background': 'transparent', 'primaryColor': '#FFF7E6', 'primaryTextColor': '#5A3A00', 'primaryBorderColor': '#F59E0B', 'lineColor': '#6366F1', 'secondaryColor': '#E8F5FF', 'tertiaryColor': '#F3E8FF'}}}%%
flowchart TB
  %% ---------- 样式 ----------
  classDef user fill:#E8F5FF,stroke:#1B6EF3,stroke-width:2px,color:#0B2A5B,stroke-dasharray: 0;
  classDef claude fill:#FFF7E6,stroke:#F59E0B,stroke-width:2px,color:#5A3A00,stroke-dasharray: 0;
  classDef codex fill:#F3E8FF,stroke:#7C3AED,stroke-width:2px,color:#2E1065,stroke-dasharray: 0;
  classDef decision fill:#FFFFFF,stroke:#6366F1,stroke-width:2px,color:#111827,stroke-dasharray: 5 5;

  %% ---------- Phase 1: 方案评审 ----------
  subgraph P1["Phase 1: Plan Review（方案对抗式迭代）"]
    direction TB
    U1["User: 提交 Plan"]:::user
    C1["Claude: 将 Plan 交给 Codex 进行批判性 Review"]:::claude
    X1["Codex: 输出 Review（10+ 个 issue，Critical/High/Medium/Low）"]:::codex
    C2["Claude: 逐条评估并优化 Plan"]:::claude
    D1{"Status?"}:::decision

    U1 --> C1 --> X1 --> C2 --> D1
    D1 -- "NEEDS_REVISION（循环 A）" --> C1
  end

  %% ---------- Phase 2: 方案执行 ----------
  subgraph P2["Phase 2: Plan Execute（编排式代码实现）"]
    direction TB
    C3["Claude: 按批次拆分，派发本批次给 Codex 实现"]:::claude
    X2["Codex: 实现代码变更（执行者）"]:::codex
    C4["Claude: 只读 Code Review（对齐 Plan / 质量 / Build）"]:::claude
    C5["Claude: 写入 Review（issue 列表）"]:::claude
    D2{"Verdict?"}:::decision
    D3{"还有未完成步骤?"}:::decision
    Done([Complete]):::decision

    C3 --> X2 --> C4 --> C5 --> D2
    D2 -- "NEEDS_FIX（循环 B）" --> X2
    D2 -- "APPROVED" --> D3
    D3 -- "YES（循环 C：下一批次）" --> C3
    D3 -- "NO" --> Done
  end

  %% ---------- 阶段转换 ----------
  D1 -- "APPROVED / MOSTLY_GOOD" --> C3
```

### 核心概念

| 概念 | 说明 |
|------|------|
| **对抗性 (Adversarial)** | Codex 不是助手而是"挑刺者"——它的工作是找毛病 |
| **迭代性 (Iterative)** | 不是一次通过，而是多轮往返直到质量门通过 |
| **角色分离 (Role Separation)** | User 定义做什么，Claude 编排怎么做，Codex 执行 |
| **反馈闭环 (Feedback Loops)** | Review → Fix → Re-review 的循环（循环 A、B、C）|

### 三个循环

- **循环 A（方案精修）**: Review 发现问题 → 优化方案 → 再 Review → ... → APPROVED
- **循环 B（代码修复）**: Code Review 发现 bug → Codex 修复 → 再 Review → ... → APPROVED
- **循环 C（批次处理）**: 完成当前批次 → 下一批次 → ... → 全部完成

## License

MIT
