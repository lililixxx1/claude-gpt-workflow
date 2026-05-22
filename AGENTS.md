# Repository Guidelines

## Project Structure & Module Organization

This repository contains Claude Code workflow skills, helper scripts, hooks, and documentation.

- `codex-go/`: smart entry skill for selecting workflow strategy.
- `codex/`: Codex delegation skill, including role prompts in `codex/roles/` and the main Bash wrapper at `codex/scripts/ask_codex.sh`.
- `plan-review/` and `plan-execute/`: skills for plan review and plan execution workflows.
- `hooks/`: Node.js Claude Code hooks for task-state injection.
- `docs/`: supporting documentation, including the task-state schema.
- `README.md` and `README_zh.md`: primary usage documentation.

No generated build artifacts or dependency directories should be committed.

## Build, Test, and Development Commands

There is no package manifest or build pipeline in this repository. Validate changes with focused local checks:

```bash
bash -n codex/scripts/ask_codex.sh
node --check hooks/session-start.js
node --check hooks/workflow-state.js
```

Use the skill wrapper manually when testing workflow behavior:

```bash
codex/scripts/ask_codex.sh "Review this repository" --read-only --role reviewer
```

## Coding Style & Naming Conventions

Keep Markdown concise and task-oriented. Use fenced code blocks for commands and relative paths for repository files.

Bash scripts should use `set -euo pipefail`, quote variables, prefer small functions, and keep option parsing explicit. Node hook scripts should remain dependency-free, use CommonJS, and handle malformed local task files defensively.

Use lowercase kebab-case for skill directories and Markdown file names where practical, matching existing paths such as `plan-review/` and `task-system.md`.

## Testing Guidelines

No formal test framework is configured. For script changes, run syntax checks and at least one manual command path relevant to the change. For hook changes, verify behavior against a temporary `.cgpt/tasks/<id>/task.json` fixture when possible.

Document-only changes should be checked for accurate paths, commands, and consistency between `README.md` and `README_zh.md` when both are affected.

## Commit & Pull Request Guidelines

The current history uses Conventional Commit style, for example:

```text
feat: Claude + Codex collaborative workflow with smart entry, roles, parallel execution
```

Prefer concise commit messages with a clear type such as `feat:`, `fix:`, `docs:`, or `chore:`.

Pull requests should include a short summary, affected skills or scripts, validation commands run, and any user-facing workflow changes. Include screenshots only when documenting UI or rendered Markdown behavior.

## Agent-Specific Instructions

Preserve the repository's role separation: Claude orchestrates and reviews, while Codex performs delegated execution in these workflows. Keep changes minimal, avoid adding new dependencies unless required, and update documentation whenever command behavior or task-state structure changes.
