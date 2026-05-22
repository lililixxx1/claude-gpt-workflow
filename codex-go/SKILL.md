---
name: codex-go
description: Smart entry point — describe what you want and the engine delegates to Codex for research, planning, documentation, or execution. Claude only reviews results and grants permissions.
---

# Codex Go Skill

## Purpose

When the user runs `/codex-go <description>`, use this as the smart entry point
for Codex-only workflows. The user describes the outcome; Claude quickly
classifies the request, selects the strategy, invokes Codex through
`ask_codex.sh`, reviews the results, and reports status.

**Core principle: Claude never writes business code. All actual work is done by
Codex. Claude only orchestrates, reviews, updates workflow state, and asks the
user for approval or permission when needed.**

## Usage

```text
/codex-go <description>
```

## Step 1: Intent Analysis

Perform a fast assessment based only on the user's description. Do not read the
codebase for this step.

Assess:

| Dimension | Values | Guidance |
|-----------|--------|----------|
| Task type | `research`, `plan`, `document`, `implement`, `review`, `fix`, `full-cycle` | Choose the dominant intent. Use `full-cycle` when research, planning, implementation, and review are all implied. |
| Complexity | `S`, `M`, `L`, `XL` | `S`: single file and clear. `M`: 2-5 files. `L`: 5+ files or cross-module. `XL`: architecture-level or broad migration. |
| Risk | `low`, `medium`, `high` | Mark `high` for auth, database, API contracts, encryption, data migration, payments, permissions, or security-sensitive behavior. |

Keep this to a 5-second assessment. It is a routing decision, not a deep
investigation.

## Step 2: Strategy Selection

Use this Codex-only strategy matrix:

| Strategy | When | Codex flow | Gate |
|----------|------|------------|------|
| `quick-research` | Research, feasibility, comparison | `researcher --read-only` | None |
| `codex-plan` | Plan or design output | `planner`, optional fresh `reviewer` | User approval before implementation |
| `docs-update` | Documentation-only work | `builder` scoped to docs | Claude review |
| `guided-implement` | Small/medium implementation | plan if needed -> `builder` -> fresh `reviewer` | Plan approval for M+ |
| `fix-loop` | Bug, regression, failing test | diagnose -> `builder` -> review/fix loop | Claude approves final result |
| `review-audit` | Code or plan review | fresh `reviewer --read-only`, optional cross-review | Findings only |
| `full-cycle` | Larger feature or unclear scope | research -> plan -> approval -> implement -> quality gates -> review | Hard stop before code changes |

Rules:

- Use `research` for investigation, codebase understanding, feasibility, and
  trade-off analysis.
- Use `plan` when the requested output is a plan or implementation strategy.
- Use `document` when the requested output is documentation files or docs
  updates.
- Use `implement` when the user asks for a concrete code or config change.
- Use `review` when the user asks to inspect existing changes or a module.
- Use `fix` when a defect, failing test, race condition, regression, or
  concrete problem is described.
- Use `full-cycle` when the user asks for a substantial feature without an
  existing approved plan.

## Step 3: Task Creation

For `M`, `L`, and `XL` tasks, create project-local task state before invoking
Codex:

```text
.cgpt/tasks/{task-id}/task.json
```

Use a stable kebab-case `task-id` derived from the request. Set:

```json
{
  "id": "{task-id}",
  "title": "{short title}",
  "status": "in_progress",
  "strategy": "{quick-research|codex-plan|docs-update|guided-implement|fix-loop|review-audit|full-cycle}",
  "currentPhase": "{initial phase}",
  "nextAction": "{next Codex phase}",
  "gate": null,
  "type": "{task type}",
  "complexity": "{S|M|L|XL}",
  "risk": "{low|medium|high}",
  "createdAt": "{ISO timestamp}",
  "updatedAt": "{ISO timestamp}"
}
```

Also create `.cgpt/tasks/{task-id}/codex-sessions.json` when the workflow has
multiple phases. Store phase sessions there after each Codex call.

For `S` tasks, skip task creation and invoke Codex directly.

## Step 4: Execute Strategy

Invoke Codex only through the bundled script:

```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Task prompt" \
  --workspace "{project-path}" \
  --role "{builder|reviewer|researcher|planner}"
```

Use options according to phase:

| Need | Option |
|------|--------|
| Persistent M+ task state | `--task-id "{task-id}"` |
| Continue a phase with context | `--session "{session_id}"` |
| Research or review phase | `--read-only` |
| Large independent implementation slices | `--parallel "{parallel-task-file}" --task-id "{task-id}"` |
| Higher scrutiny | `--reasoning high` |

After each Codex phase:

1. Read the `output_path` printed by `ask_codex.sh`.
2. Extract and save `session_id` for the phase.
3. Review Codex output for quality, scope, plan alignment, and tests.
4. Update `.cgpt/tasks/{task-id}/task.json` for M+ tasks.
5. Decide whether to continue, ask for user approval, ask for permission, or
   report completion.

## Step 5: Review Gate

Claude's core responsibility is review. After Codex produces output, check:

| Check | Question |
|-------|----------|
| Scope | Did Codex only modify files within the intended scope? |
| Quality | Are there obvious bugs, security issues, missing validation, or missing error handling? |
| Plan alignment | Does the implementation match the approved plan? |
| Tests | Did relevant tests pass, or did Codex clearly explain why they could not run? |

Claude never fixes code directly.

If issues are found:

- Minor issues under roughly 10 lines: ask Codex to fix them via the relevant
  builder session using `--session`.
- Major issues, unclear scope changes, security concerns, or failed quality
  gates: report findings to the user and ask how to proceed.

## Approval and Permission Gates

- **Hard stop at plan approval:** For M+ tasks that include implementation,
  stop after Codex produces the plan. Show the plan summary to the user and ask
  for explicit approval before Codex executes code changes.
- **Permission escalation:** If Codex hits a sandbox or permission restriction,
  explain the requested permission, impact, and risk to the user. Re-invoke
  Codex with the broader sandbox only after explicit user approval.
- **No automatic git commits:** Never run `git commit`, `git push`, branch
  changes, or destructive git commands unless the user explicitly asks.

## Important Rules

1. **Claude never writes code.** Claude only reviews, orchestrates, updates task
   state, and asks the user for decisions.
2. **All execution is done by Codex.** Research, planning, documentation,
   implementation, fixes, and review are delegated to Codex roles.
3. **Escalate permissions explicitly.** If Codex hits a sandbox restriction,
   Claude asks the user whether to grant broader permissions, then re-invokes
   Codex with the appropriate sandbox level only after approval.
4. **No automatic git commits.** Never commit, push, reset, or change branches
   unless the user explicitly asks.
5. **Reuse sessions for continuity.** Reuse Codex sessions across phases when
   they are part of the same workflow.
6. **Use fresh sessions for review.** Review phases use a new Codex session, not
   the builder session, to reduce confirmation bias.
7. **Stop at plan approval.** For M+ tasks with implementation, show the plan to
   the user and wait for explicit approval before Codex executes.

## Session Policy

- Reuse Codex sessions across related phases whenever continuity matters.
- Store session ids in `.cgpt/tasks/{task-id}/codex-sessions.json` for M+ tasks.
- Use the builder or planner session for follow-up implementation or minor
  fixes.
- Use a fresh Codex session for review phases to reduce confirmation bias.
- For `L`/`XL` review, run a second fresh reviewer session as cross-review when
  the risk or blast radius warrants it.

## Parallel Execution Policy

Use `--parallel` only when implementation can be split into independent file
groups with clear ownership. Create a task definition file under the task
directory, for example:

```text
.cgpt/tasks/{task-id}/parallel.tasks
```

Each subtask must have:

- A stable `id`
- An explicit `files` list
- Optional `dependencies`
- A focused task body

Do not parallelize tightly coupled changes where each worker would need to edit
the same files.

## Report Format

After completion, report:

```markdown
## Task Complete: {task-id}

| Item | Detail |
|------|--------|
| Type | {type} |
| Strategy | {named strategy} |
| Codex calls | {N} |
| Files changed | {N} |
| Tests | pass/fail/not run |
| Review | {findings} |
```

For `S` tasks without a task id, use `Task Complete: direct-codex-run`.

If stopped at a plan approval gate, report the selected strategy, plan summary,
risks, and the exact approval needed before implementation.
