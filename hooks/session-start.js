#!/usr/bin/env node
// Hook: session-start
// Event: SessionStart
// Re-injects active task + plan + review context into new/compacted sessions.

const fs = require('fs');
const path = require('path');

process.stdin.on('data', () => {});

process.stdin.on('end', () => {
  try {
    const cwd = process.cwd();
    const tasksDir = path.join(cwd, '.cgpt', 'tasks');
    if (!fs.existsSync(tasksDir)) return;

    let entries;
    try {
      entries = fs.readdirSync(tasksDir, { withFileTypes: true });
    } catch { return; }

    let output = '';

    for (const entry of entries) {
      if (!entry.isDirectory() || entry.name === 'archive') continue;

      const taskPath = path.join(tasksDir, entry.name);
      const taskJson = path.join(taskPath, 'task.json');
      if (!fs.existsSync(taskJson)) continue;

      let task;
      try {
        task = JSON.parse(fs.readFileSync(taskJson, 'utf8'));
      } catch {
        console.error(`[cgpt] warning: invalid JSON in ${taskJson}`);
        continue;
      }

      if (task.status !== 'in_progress') continue;

      output += `\n## Active Task: ${task.id}\n`;
      output += `- Status: ${task.status}\n`;
      output += `- Phase: ${task.currentPhase || task.lastPhase || 'N/A'}\n`;
      output += `- Strategy: ${task.strategy || 'N/A'}\n`;
      if (task.sessionId) {
        output += `- Session: ${task.sessionId}\n`;
      }

      const planFile = path.join(taskPath, 'plan.md');
      if (fs.existsSync(planFile)) {
        const plan = fs.readFileSync(planFile, 'utf8');
        if (plan.length > 3000) {
          output += `\n### Plan (first 3000 chars)\n${plan.slice(0, 3000)}\n...(truncated)\n`;
        } else {
          output += `\n### Plan\n${plan}\n`;
        }
      }

      const reviewFile = path.join(taskPath, 'review.md');
      if (fs.existsSync(reviewFile)) {
        const review = fs.readFileSync(reviewFile, 'utf8');
        const lastRound = review.split('---').pop();
        output += `\n### Latest Review\n${lastRound.trim()}\n`;
      }

      const sessionsFile = path.join(taskPath, 'codex-sessions.json');
      if (fs.existsSync(sessionsFile)) {
        let sessions;
        try {
          sessions = JSON.parse(fs.readFileSync(sessionsFile, 'utf8'));
          output += `\n### Codex Sessions\n${JSON.stringify(sessions, null, 2)}\n`;
        } catch {
          console.error(`[cgpt] warning: invalid JSON in ${sessionsFile}`);
        }
      }
    }

    if (output) {
      console.log(`<cgpt-context>${output}\n</cgpt-context>`);
    }
  } catch (err) {
    console.error(`[cgpt] session-start error: ${err.message}`);
  }
});
