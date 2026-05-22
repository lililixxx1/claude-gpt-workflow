# Claude-GPT Workflow Skills

[中文](./README_zh.md) | English

A lightweight Claude Code workflow for Codex-led execution and Claude-reviewed delivery. Claude orchestrates, reviews, and handles approval or permission gates; Codex performs research, planning, documentation, implementation, fixes, and review passes through the bundled wrapper.

## Recommended Entry Point: `/codex-go`

Use `/codex-go` first for most work. Describe what you want, and the workflow
auto-detects whether the request is research, planning, documentation,
implementation, review, bug fixing, or a full-cycle feature.

**Core principle:** Claude is the reviewer and orchestrator; Codex is the sole executor. All research, planning, documentation, implementation, fixes, and review passes are delegated to Codex. Claude validates results, improves plans, and asks the user before approvals, permission escalation, or git actions.

**Usage:**

```text
/codex-go Research how authentication works in this codebase
/codex-go Add a health check endpoint at /api/health
/codex-go Implement JWT authentication for all API endpoints
```

### Strategy Matrix

`/codex-go` maps the request to a named strategy, then invokes Codex through `ask_codex.sh`.

| Strategy | When | Codex flow | Gate |
|----------|------|------------|------|
| `quick-research` | Codebase research, feasibility, comparison | `researcher --read-only` | None |
| `codex-plan` | Plan or design request | `planner`, optional fresh `reviewer` | User approval before implementation |
| `docs-update` | Documentation-only work | `builder` scoped to docs | Claude review |
| `guided-implement` | Small/medium implementation | plan if needed -> `builder` -> `reviewer` | Plan approval for M+ |
| `fix-loop` | Known bug or failing test | diagnose -> `builder` -> review/fix loop | Claude approves final result |
| `review-audit` | Code or plan review | fresh `reviewer --read-only`, optional cross-review | Findings only |
| `full-cycle` | Larger feature or unclear scope | research -> plan -> approval -> implement -> quality gates -> review | Hard stop before code changes |

For M+ implementation workflows, `/codex-go` stops after planning and asks for
explicit approval before Codex makes code changes.

## Skills

### 1. [codex-go](./codex-go/)
Smart entry point for Codex-only workflows. It classifies the request, chooses a
strategy, creates task state for M+ work, invokes Codex phases, and lets Claude
review the outputs.

**Trigger:** `/codex-go <description>`

### 2. [codex](./codex/)
Delegates coding tasks to Codex CLI for execution. CodeX is a cost-effective, strong coder — great for batch refactoring, code generation, multi-file changes, and multi-turn implementation tasks.

Based on [oil-oil/codex](https://github.com/oil-oil/codex).

**Usage:**
```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Your request"
```

### 3. [plan-review](./plan-review/)
Reviews a technical plan via Codex and iteratively refines it. Uses adversarial review to improve plan quality before implementation.

**Trigger:** `/plan-review <plan-file-path>`

### 4. [plan-execute](./plan-execute/)
Executes a finalized plan by delegating coding to Codex. Claude orchestrates, Codex codes, Claude reviews, Codex fixes — iterating until quality passes.

**Trigger:** `/plan-execute <plan-file-path>`

> **Note**
>
> After Claude enters `plan` mode, plan files are stored under `~/.claude` by default. You can change the plan storage directory in `~/.claude/settings.json`; for example, the config below stores plans in the current project's `./plans` directory:
>
> ```json
> {
>   "env": {},
>   "plansDirectory": "./plans"
> }
> ```

## Installation

### Option 1: npx skills add (Recommended)

```bash
npx skills add longranger2/claude-gpt-workflow
```

### Option 2: Local install script

```bash
bash scripts/install.sh
```

The script copies skills and hooks, then asks you to review your Claude Code hook settings.

### Option 3: Manual installation

Copy skills to your Claude Code skills directory:
```bash
cp -r codex-go/ ~/.claude/skills/
cp -r plan-review/ ~/.claude/skills/
cp -r plan-execute/ ~/.claude/skills/
cp -r codex/ ~/.claude/skills/
```

## Task System

Project-local task persistence under `.cgpt/tasks/` for multi-phase workflows.
The Codex skill writes state via `--task-id`. See [docs/task-system.md](./docs/task-system.md)
for the full schema and lifecycle.

```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Implement the next batch" \
  --task-id my-task-id --role builder
```

## Hooks

Three Claude Code hooks are provided:

| Hook | Event | Purpose |
|------|-------|---------|
| `hooks/workflow-state.js` | `UserPromptSubmit` | Injects a compact `<cgpt-state>` breadcrumb for the active task. |
| `hooks/session-start.js` | `SessionStart` | Re-injects active task context, plan, latest review, and Codex session ids after a new or compacted session starts. |
| `hooks/codex-context.js` | `PreToolUse` | Optional hook that injects active task context before Codex wrapper calls. |

Install them by copying the scripts to your Claude hooks directory:

```bash
mkdir -p ~/.claude/hooks
cp hooks/workflow-state.js ~/.claude/hooks/
cp hooks/session-start.js ~/.claude/hooks/
cp hooks/codex-context.js ~/.claude/hooks/
chmod +x ~/.claude/hooks/workflow-state.js ~/.claude/hooks/session-start.js ~/.claude/hooks/codex-context.js
```

## Documentation

- [Architecture](./docs/architecture.md) explains the Claude/Codex role split, task lifecycle, hooks, and permission gates.
- [Quality Gates](./docs/quality-gates.md) defines the validation checklist used after Codex execution.
- [Task System](./docs/task-system.md) documents `.cgpt/tasks/` state and hook integration.

## Workflow

```mermaid
%%{init: {'theme': 'base', 'themeVariables': { 'clusterBkg': 'transparent', 'background': 'transparent', 'primaryColor': '#FFF7E6', 'primaryTextColor': '#5A3A00', 'primaryBorderColor': '#F59E0B', 'lineColor': '#6366F1', 'secondaryColor': '#E8F5FF', 'tertiaryColor': '#F3E8FF'}}}%%
flowchart TB
  %% ---------- Styles ----------
  classDef user fill:#E8F5FF,stroke:#1B6EF3,stroke-width:2px,color:#0B2A5B,stroke-dasharray: 0;
  classDef claude fill:#FFF7E6,stroke:#F59E0B,stroke-width:2px,color:#5A3A00,stroke-dasharray: 0;
  classDef codex fill:#F3E8FF,stroke:#7C3AED,stroke-width:2px,color:#2E1065,stroke-dasharray: 0;
  classDef decision fill:#FFFFFF,stroke:#6366F1,stroke-width:2px,color:#111827,stroke-dasharray: 5 5;

  %% ---------- Phase 1: Plan Review ----------
  subgraph P1["Phase 1: Plan Review (Adversarial Iteration)"]
    direction TB
    U1["User: Submit Plan"]:::user
    C1["Claude: Delegate to Codex for Critical Review"]:::claude
    X1["Codex: Output Review (10+ issues, Critical/High/Medium/Low)"]:::codex
    C2["Claude: Evaluate & Refine Plan"]:::claude
    D1{"Status?"}:::decision

    U1 --> C1 --> X1 --> C2 --> D1
    D1 -- "NEEDS_REVISION (Loop A)" --> C1
  end

  %% ---------- Phase 2: Plan Execute ----------
  subgraph P2["Phase 2: Plan Execute (Orchestrated Implementation)"]
    direction TB
    C3["Claude: Dispatch batch to Codex for implementation"]:::claude
    X2["Codex: Implement code changes (Executor)"]:::codex
    C4["Claude: Read-only Code Review (Alignment / Quality / Build)"]:::claude
    C5["Claude: Write Review (issue list)"]:::claude
    D2{"Verdict?"}:::decision
    D3{"More steps remaining?"}:::decision
    Done([Complete]):::decision

    C3 --> X2 --> C4 --> C5 --> D2
    D2 -- "NEEDS_FIX (Loop B)" --> X2
    D2 -- "APPROVED" --> D3
    D3 -- "YES (Loop C: next batch)" --> C3
    D3 -- "NO" --> Done
  end

  %% ---------- Phase Transition ----------
  D1 -- "APPROVED / MOSTLY_GOOD" --> C3
```

### Core Concepts

| Concept | Description |
|---------|-------------|
| **Adversarial** | Codex acts as a "nitpicker", not an assistant — its job is to find flaws |
| **Iterative** | Not one-shot; multiple rounds of back-and-forth until quality gates pass |
| **Role Separation** | User defines what, Claude orchestrates how, Codex executes |
| **Feedback Loops** | Review → Fix → Re-review cycles (Loops A, B, C) |

### The Three Loops

- **Loop A (Plan Refinement)**: Review finds issues → Refine plan → Re-review → ... → APPROVED
- **Loop B (Code Fixing)**: Code review finds bugs → Codex fixes → Re-review → ... → APPROVED  
- **Loop C (Batch Processing)**: Complete current batch → Next batch → ... → All done

## License

MIT
