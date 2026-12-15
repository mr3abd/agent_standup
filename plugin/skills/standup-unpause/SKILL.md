---
name: standup-unpause
description: Turn Agent Stand-Up syncing back on after a pause. Use when the user wants syncing to continue.
allowed-tools: Bash(node *)
---

Run this command and tell the user what it printed, in plain words:

```
node "${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" unpause
```
