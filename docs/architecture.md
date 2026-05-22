# Architecture Overview

This project is intentionally smaller than multi-model workflow engines. Its core
shape is Codex-led execution with Claude-reviewed delivery.

## Role Split

- User defines the goal, constraints, and approval decisions.
- Claude classifies intent, chooses a strategy, invokes Codex, reviews outputs,
  improves plans, and asks for approval or permission escalation.
- Codex performs all execution: research, planning, documentation, code changes,
  fixes, and review passes.

Claude should not write business code inside these workflows. If a result needs
changes, Claude sends the issue back to Codex through `ask_codex.sh`.

## Entry Points

`/codex-go` is the preferred entry. It routes requests to named strategies such
as `quick-research`, `codex-plan`, `guided-implement`, `fix-loop`,
`review-audit`, and `full-cycle`.

The lower-level `codex` skill provides the wrapper contract:

```bash
~/.claude/skills/codex/scripts/ask_codex.sh "Task" --role builder
```

## Task State

Medium and larger work uses project-local state under `.cgpt/tasks/<task-id>/`.
The task file records status, strategy, phase, next action, latest Codex session,
and latest output. Runtime state is ignored by git unless a human explicitly
chooses to keep it as documentation.

## Hooks

- `workflow-state.js` injects a compact active-task breadcrumb every turn.
- `session-start.js` restores plan, review, and session context after compaction
  or a new session.
- `codex-context.js` is optional. It injects active task context before Codex
  wrapper calls so delegated work starts with the current plan and review state.

## Gates

Implementation workflows stop after planning for M+ tasks. Claude summarizes the
plan and asks the user before Codex writes code. Permission escalation follows
the same model: Claude explains the requested permission and only re-invokes
Codex after approval.

After execution, Claude applies the quality gates in `docs/quality-gates.md` and
sends any fixes back to Codex.
