# Task Persistence System

The task system stores workflow state under the project-local `.cgpt/tasks/`
directory. It is designed as runtime metadata for Claude + Codex orchestration,
not as source code or release metadata.

## Task Directory Structure

Each task owns one directory named by its task id:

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

`task-id` should be stable kebab-case, for example
`add-task-persistence-hooks`.

## `task.json` Schema

`task.json` is the current task state. Agents and hooks should treat unknown
fields as forward-compatible metadata and preserve them when updating the file.

```json
{
  "id": "kebab-case-task-id",
  "title": "Human-readable task title",
  "status": "pending|in_progress|completed|failed|archived",
  "strategy": "research|plan|implement|review|full-cycle",
  "currentPhase": "research|planning|implementation|review|completed",
  "nextAction": "Description of what happens next",
  "gate": null,
  "complexity": "S|M|L|XL",
  "createdAt": "ISO timestamp",
  "updatedAt": "ISO timestamp",
  "sessionId": "latest codex session id",
  "outputPath": "latest codex output path",
  "role": "builder|reviewer|researcher|planner",
  "exitCode": 0,
  "retries": 0
}
```

### Field Notes

| Field | Purpose |
| --- | --- |
| `id` | Stable kebab-case task identifier. Must match the task directory name. |
| `title` | Human-readable task name for status summaries. |
| `status` | Current lifecycle status: `pending`, `in_progress`, `completed`, `failed`, or `archived`. |
| `strategy` | Overall workflow shape: `research`, `plan`, `implement`, `review`, or `full-cycle`. |
| `currentPhase` | Active phase: `research`, `planning`, `implementation`, `review`, or `completed`. |
| `nextAction` | Short breadcrumb describing what should happen next. |
| `gate` | Optional quality gate state or blocking condition. Use `null` when no gate is active. |
| `complexity` | Estimated task size: `S`, `M`, `L`, or `XL`. |
| `createdAt` | ISO timestamp for initial task creation. |
| `updatedAt` | ISO timestamp for the latest state update. |
| `sessionId` | Latest Codex session id returned by `ask_codex.sh`. |
| `outputPath` | Latest Codex output markdown path. |
| `role` | Codex role used for the latest invocation. |
| `exitCode` | Latest Codex process exit code. |
| `retries` | Number of retries used by the latest invocation. |

## `codex-sessions.json` Schema

`codex-sessions.json` maps workflow phases to Codex thread ids. Use stable keys
for major phases and numbered keys for repeated fix rounds.

```json
{
  "research": "thread_xxx",
  "plan": "thread_yyy",
  "implementation": "thread_zzz",
  "review": "thread_aaa",
  "fix_1": "thread_bbb"
}
```

## Lifecycle

1. A task is created when work starts by manually creating
   `.cgpt/tasks/{task-id}/task.json`, or by an orchestrating skill such as
   `codex-go`. Passing `--task-id` to `codex/scripts/ask_codex.sh` writes
   or updates the latest execution snapshot, but does not infer title,
   strategy, complexity, or next action by itself.
2. Task files are updated after each Codex invocation. At minimum,
   `task.json` should reflect the latest status, phase, session id, output path,
   exit code, retry count, and next action. When an existing task is
   `in_progress`, `ask_codex.sh` preserves that status after a successful
   phase so hooks continue to surface the active workflow.
3. Optional files are added only when useful:
   `requirements.md` for clarified requirements, `plan.md` for execution plans,
   `context.jsonl` for file references, `review.md` for review results, and
   `fix-log.jsonl` for fix history.
4. When a task is completed, archive it to:

   ```text
   .cgpt/tasks/archive/YYYY-MM/{task-id}/
   ```

5. Task state is runtime workflow data and should never be auto-committed to
   git. Commit it only when a human intentionally decides that task metadata is
   useful project documentation.

## Hook Integration

The task system is designed to be consumed by Claude Code hooks:

- `hooks/workflow-state.js` runs on `UserPromptSubmit` and injects a compact
  active-task breadcrumb.
- `hooks/session-start.js` runs on `SessionStart` and re-injects active task
  context, including plan, latest review, and Codex sessions.
- `hooks/codex-context.js` can run on `PreToolUse` for Bash calls and injects
  active task context before Codex wrapper invocations.

Hooks silently do nothing when no active task exists.
