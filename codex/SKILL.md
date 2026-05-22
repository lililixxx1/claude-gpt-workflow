---
name: codex
description: Delegate coding tasks to Codex CLI for execution, or discuss implementation approaches with it. CodeX is a cost-effective, strong coder — great for batch refactoring, code generation, multi-file changes, test writing, and multi-turn implementation tasks. Use when the plan is clear and needs hands-on coding. Claude handles architecture, strategy, copywriting, and ambiguous problems better.
---

# CodeX — Your Codex Coding Partner

Delegate coding execution to Codex CLI. CodeX turns clear plans into working code.

## Critical rules

- ONLY interact with CodeX through the bundled shell script. NEVER call `codex` CLI directly.
- Run the script ONCE per task. If it succeeds (exit code 0), read the output file and proceed. Do NOT re-run or retry.
- Do NOT read or inspect the script source code. Treat it as a black box.
- ALWAYS quote file paths containing brackets, spaces, or special characters when passing to the script (e.g. `--file "src/app/[locale]/page.tsx"`). Unquoted `[...]` triggers zsh glob expansion.
- **Keep the task prompt focused.** Aim for under ~500 words. Describe WHAT to do and key constraints, not step-by-step HOW. CodeX is an autonomous agent with full workspace access — it reads files, explores code, and figures out implementation details on its own.
- **Never paste file contents into the prompt.** Use `--file` to point CodeX to key files — it reads them directly. Duplicating file contents in the prompt wastes tokens and adds no value.
- **Don't reference or describe the SKILL.md itself in the prompt.** CodeX doesn't need to know about this skill's configuration.

## How to call the script

The script path is:

```
~/.claude/skills/codex/scripts/ask_codex.sh
```

Minimal invocation:

```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Your request in natural language"
```

With file context:

```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Refactor these components to use the new API" \
  --file src/components/UserList.tsx \
  --file src/components/UserDetail.tsx
```

Multi-turn conversation (continue a previous session):

```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Also add retry logic with exponential backoff" \
  --session <session_id from previous run>
```

The script prints on success:

```
session_id=<thread_id>
output_path=<path to markdown file>
```

Read the file at `output_path` to get CodeX's response. Save `session_id` if you plan follow-up calls.

## Decision policy

Call CodeX when at least one of these is true:

- The implementation plan is clear and needs coding execution.
- The task involves batch refactoring, code generation, or repetitive changes.
- Multiple files need coordinated modifications following a defined pattern.
- You want a practitioner's perspective on whether a plan is feasible.
- The task is cost-sensitive and doesn't require deep architectural reasoning.
- Writing or updating tests based on existing code.
- Simple-to-moderate bug fixes where the root cause is identified.

## Workflow

1. Design the solution and identify the key files involved.
2. Run the script with a clear, concise task description. Tell CodeX the goal and constraints, not step-by-step implementation details — it figures those out itself. For discussion, use a question-oriented task with `--read-only`.
3. Pass relevant files with `--file` (2-6 high-signal entry points; CodeX has full workspace access and will discover related files on its own).
4. Read the output — CodeX executes changes and reports what it did.
5. Review the changes in your workspace.

For multi-step projects, use `--session <id>` to continue with full conversation history. For independent parallel tasks, use the Task tool with `run_in_background: true`.

For independent implementation slices with explicit file ownership, use
`--parallel <file>` with a task definition file. The script executes each
dependency layer in parallel and writes per-subtask output under the current
task directory.

## Options

- `--workspace <path>` — Target workspace directory (defaults to current directory).
- `--file <path>` — Point CodeX to key entry-point files (repeatable, workspace-relative or absolute). Don't duplicate their contents in the prompt.
- `--session <id>` — Resume a previous session for multi-turn conversation.
- `--model <name>` — Override model (default: uses Codex config).
- `--reasoning <level>` — Reasoning effort: `low`, `medium`, `high` (default: `medium`). Use `high` for code review, debugging, complex refactoring, or root cause analysis.
- `--sandbox <mode>` — Override sandbox policy (default: workspace-write via full-auto).
- `--read-only` — Read-only mode for pure discussion/analysis, no file changes.
- `--timeout <seconds>` — Maximum Codex runtime before exiting with `124` (default: `7200`).
- `--retry <count>` — Retry retryable failures up to this count (default: `0`).
- `--role <builder|reviewer|researcher|planner>` — Prepend a built-in role instruction to the task prompt.
- `--task-id <id>` — Write execution state to `.cgpt/tasks/<id>/task.json`.
- `--parallel <file>` — Execute a parallel task definition file. Requires
  `--task-id <id>` so subtask outputs can be written to
  `.cgpt/tasks/<task-id>/outputs/<sub-task-id>.md`.

## Role prompt files

Role prompts live in:

```text
codex/roles/
├── builder.md
├── reviewer.md
├── researcher.md
└── planner.md
```

When `--role <name>` is passed, the script first reads
`codex/roles/<name>.md` and prepends it to the task prompt. If the role file is
missing, the script falls back to its built-in role text for backward
compatibility.

Use the roles by task shape:

| Role | Use case |
|------|----------|
| `builder` | Scoped implementation work. Best paired with explicit file ownership. |
| `reviewer` | Critical code or plan review with severity levels and verdict. |
| `researcher` | Read-only investigation and analysis. |
| `planner` | Read-only implementation planning with affected files and verification steps. |

## Parallel execution

Use `--parallel <file>` when a task can be split into independently owned file
scopes. The definition file uses repeated `---TASK---` blocks:

```text
---TASK---
id: task-a
files: src/model.ts, src/store.ts
---CONTENT---
Implement the data model and store for user authentication.
Follow existing patterns in src/models/.
Run: pnpm test
---TASK---
id: task-b
files: src/api.ts, src/routes.ts
dependencies: task-a
---CONTENT---
Implement auth API endpoints using the model/store from task-a.
Follow existing route patterns.
Run: pnpm test
```

Supported metadata:

| Field | Required | Description |
|-------|----------|-------------|
| `id` | Yes | Stable subtask id. Use letters, numbers, dots, underscores, or hyphens. |
| `files` | Yes | Comma-separated file scope for the subtask. |
| `dependencies` | No | Comma-separated task ids that must complete first. |

Invocation:

```bash
~/.claude/skills/codex/scripts/ask_codex.sh \
  --parallel tasks.parallel \
  --task-id auth-work \
  --role builder
```

Behavior:

- The script parses the task file, validates dependencies, and groups tasks by
  topological dependency layer.
- Tasks in the same layer run concurrently in background processes.
- Dependent layers start only after the previous layer succeeds.
- Each subtask invokes Codex with `--full-auto`.
- Each subtask prompt is prefixed with:

  ```text
  You may ONLY modify these files: {files list}. Modifying any other file is a violation.
  ```

- Per-subtask outputs are written to
  `.cgpt/tasks/<task-id>/outputs/<sub-task-id>.md`.
- The main output path contains a combined summary report.

Parallel summary output:

```markdown
## Parallel Execution Summary

| Task ID | Status | Files | Duration |
|---------|--------|-------|----------|
| task-a | ✅ OK | 2 | 45s |
| task-b | ✅ OK | 2 | 32s |

### task-a
{codex output for task-a}

### task-b
{codex output for task-b}
```

Exit codes:

| Code | Meaning |
|------|---------|
| `0` | All subtasks succeeded. |
| `2` | At least one subtask failed, or the task definition is invalid. |
| `125` | At least one subtask exhausted its retry budget. |

## Task persistence

Use `--task-id <id>` for multi-phase work that needs durable state across
Claude/Codex turns:

```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Implement the next task batch" \
  --task-id add-task-persistence \
  --role builder
```

When `--task-id` is provided, the script writes or updates the latest execution snapshot at:

```text
.cgpt/tasks/<task-id>/task.json
```

The task directory is project-local runtime state:

```text
.cgpt/tasks/{task-id}/
├── task.json              # Task state
├── requirements.md        # Enhanced requirements (optional)
├── plan.md                # Implementation plan (optional)
├── context.jsonl          # File references for sub-agent injection (optional)
├── codex-sessions.json    # Session IDs for each phase
├── review.md              # Review results (optional)
├── fix-log.jsonl          # Fix history
└── outputs/               # Codex output files
```

`task.json` records the latest phase/session breadcrumbs, output path, role,
exit code, retry count, and timestamps. Existing `in_progress` tasks remain
active after a successful phase so hooks can continue injecting workflow
context. For the full schema and lifecycle,
see `docs/task-system.md` in this repository.

Task state should not be auto-committed to git. Treat it as workflow metadata
unless a human explicitly chooses to preserve it as project documentation.
