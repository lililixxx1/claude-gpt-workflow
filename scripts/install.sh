#!/usr/bin/env bash
set -euo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
SKILLS_DIR="$CLAUDE_HOME/skills"
HOOKS_DIR="$CLAUDE_HOME/hooks"

mkdir -p "$SKILLS_DIR" "$HOOKS_DIR"

cp -R codex-go "$SKILLS_DIR/"
cp -R plan-review "$SKILLS_DIR/"
cp -R plan-execute "$SKILLS_DIR/"
cp -R codex "$SKILLS_DIR/"

cp hooks/workflow-state.js "$HOOKS_DIR/"
cp hooks/session-start.js "$HOOKS_DIR/"
cp hooks/codex-context.js "$HOOKS_DIR/"
chmod +x "$HOOKS_DIR/workflow-state.js" "$HOOKS_DIR/session-start.js" "$HOOKS_DIR/codex-context.js"

echo "Installed skills to $SKILLS_DIR"
echo "Installed hooks to $HOOKS_DIR"
echo "Review ~/.claude/settings.json and enable hooks according to your Claude Code setup."
