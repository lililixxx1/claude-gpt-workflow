#!/usr/bin/env node
// Hook: workflow-state
// Event: UserPromptSubmit
// Reads .cgpt/tasks/*/task.json, finds any task with status "in_progress",
// and outputs a <cgpt-state> block that Claude sees.

const fs = require('fs');
const path = require('path');

process.stdin.on('data', () => {});

process.stdin.on('end', () => {
  try {
    const candidates = [process.cwd(), process.env.HOME].filter(Boolean);
    let activeTask = null;
    let taskDir = null;

    for (const base of candidates) {
      const tasksDir = path.join(base, '.cgpt', 'tasks');
      if (!fs.existsSync(tasksDir)) continue;

      let entries;
      try {
        entries = fs.readdirSync(tasksDir, { withFileTypes: true });
      } catch { continue; }

      for (const entry of entries) {
        if (!entry.isDirectory() || entry.name === 'archive') continue;

        const taskJson = path.join(tasksDir, entry.name, 'task.json');
        if (!fs.existsSync(taskJson)) continue;

        let task;
        try {
          task = JSON.parse(fs.readFileSync(taskJson, 'utf8'));
        } catch {
          console.error(`[cgpt] warning: invalid JSON in ${taskJson}`);
          continue;
        }

        if (task.status === 'in_progress') {
          activeTask = task;
          taskDir = path.join(tasksDir, entry.name);
          break;
        }
      }

      if (activeTask) break;
    }

    if (activeTask) {
      console.log(`<cgpt-state>
Task: ${activeTask.id} (${activeTask.status})
Strategy: ${activeTask.strategy || 'N/A'}
Phase: ${activeTask.currentPhase || activeTask.lastPhase || 'N/A'}
Next: ${activeTask.nextAction || 'N/A'}
Session: ${activeTask.sessionId || 'N/A'}
Path: ${taskDir}
</cgpt-state>`);
    }
  } catch (err) {
    console.error(`[cgpt] workflow-state error: ${err.message}`);
  }
});
