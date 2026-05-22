# Quality Gates

Quality gates are Claude's review checklist after Codex completes a phase. They
keep the workflow Codex-led while preventing unreviewed changes from being
accepted.

## verify-change

Confirm the change matches the approved scope.

- Check changed files against the plan or task prompt.
- Reject unrelated refactors, formatting churn, or hidden behavior changes.
- Verify Codex reported what it changed and why.

## verify-quality

Confirm the implementation is maintainable.

- Follow existing project conventions and local abstractions.
- Keep changes simple, focused, and free of speculative features.
- Check naming, error handling, edge cases, and test coverage.
- Prefer project-native validation commands over hardcoded tool choices.

## verify-security

Run this gate for auth, permissions, secrets, data handling, network calls,
database writes, or production-facing code.

- Check input validation and authorization boundaries.
- Ensure secrets are not logged, committed, or exposed in prompts.
- Verify destructive operations require explicit user approval.
- Flag migrations, deletes, bulk updates, and production API calls as high risk.

## Gate Outcomes

- `APPROVED`: no blocking issues remain.
- `NEEDS_FIX`: Codex must fix concrete issues, then Claude reviews again.
- `NEEDS_USER_DECISION`: scope, risk, permission, or product behavior requires
  the user's explicit decision.

Claude should not patch implementation issues directly. It should write precise
findings and delegate fixes back to Codex with the relevant session id when
continuity matters.
