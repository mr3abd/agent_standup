---
name: standup-pause
description: Pause all Agent Stand-Up syncing on this machine, optionally for a number of hours. Use when the user wants to stop syncing for a while.
argument-hint: "[hours]"
allowed-tools: Bash(node *)
---

Run this command and tell the user what it printed, in plain words:

```
node "${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" pause --hours $ARGUMENTS
```

Leave out `--hours` when the user gave no number. Make clear that pausing only delays: work done while paused is sent after unpausing, and /standup-private is the way to keep a session out for good.
