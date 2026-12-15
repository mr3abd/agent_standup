---
name: standup-status
description: Show whether Agent Stand-Up is connected, whether syncing is on or paused, and whether this session will be synced. Use when the user asks about stand-up sync status.
allowed-tools: Bash(node *)
---

Run this command and tell the user what it printed, in plain words:

```
node "${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" status --session ${CLAUDE_SESSION_ID}
```
