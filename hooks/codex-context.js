#!/usr/bin/env node
// Hook: codex-context
// Event: PreToolUse (Bash)
// Injects active .cgpt task context before calls to ask_codex.sh/codex.

const fs = require('fs');
const path = require('path');

let input = '';
process.stdin.on('data', chunk => { input += chunk; });

function readJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return null;
  }
}

function findActiveTask(cwd) {
  const tasksDir = path.join(cwd, '.cgpt', 'tasks');
  if (!fs.existsSync(tasksDir)) return null;

  let entries;
  try {
    entries = fs.readdirSync(tasksDir, { withFileTypes: true });
  } catch {
    return null;
  }

  for (const entry of entries) {
    if (!entry.isDirectory() || entry.name === 'archive') continue;
    const taskDir = path.join(tasksDir, entry.name);
    const task = readJson(path.join(taskDir, 'task.json'));
    if (task && task.status === 'in_progress') return { task, taskDir };
  }
  return null;
}

function commandMentionsCodex(payload) {
  const text = JSON.stringify(payload || {});
  return text.includes('ask_codex.sh') || /\bcodex\b/.test(text);
}

process.stdin.on('end', () => {
  try {
    const payload = input.trim() ? readJsonFromString(input) : {};
    if (!commandMentionsCodex(payload)) return;

    const active = findActiveTask(process.cwd());
    if (!active) return;

    const { task, taskDir } = active;
    let output = `<cgpt-codex-context>
`;
    output += `Task: ${task.id || path.basename(taskDir)} (${task.status})
`;
    output += `Strategy: ${task.strategy || 'N/A'}
`;
    output += `Phase: ${task.currentPhase || task.lastPhase || 'N/A'}
`;
    output += `Next: ${task.nextAction || 'N/A'}
`;
    output += `TaskDir: ${taskDir}
`;

    const planFile = path.join(taskDir, 'plan.md');
    if (fs.existsSync(planFile)) {
      const plan = fs.readFileSync(planFile, 'utf8').slice(0, 2000);
      output += `
Plan:
${plan}
`;
    }

    const reviewFile = path.join(taskDir, 'review.md');
    if (fs.existsSync(reviewFile)) {
      const review = fs.readFileSync(reviewFile, 'utf8').split('---').pop().trim();
      output += `
LatestReview:
${review.slice(0, 2000)}
`;
    }

    output += `</cgpt-codex-context>`;
    console.log(output);
  } catch (err) {
    console.error(`[cgpt] codex-context error: ${err.message}`);
  }
});

function readJsonFromString(value) {
  try {
    return JSON.parse(value);
  } catch {
    return {};
  }
}
