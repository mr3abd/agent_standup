---
name: standup-resume
description: Let this session be synced to the team stand-up again after it was made private. Use when the user wants to undo making the session private.
allowed-tools: Bash(node *)
---

Run this command and tell the user what it printed, in plain words:

```
node "${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" resume --session ${CLAUDE_SESSION_ID}
```

Make clear that the whole session will be synced, including the work done while it was private.
