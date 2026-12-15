---
name: standup-preview
description: Show exactly what Agent Stand-Up would send to the team for this session, without sending anything. Use when the user wants to see or check what will be shared.
allowed-tools: Bash(node *)
---

Run this command and tell the user what it printed, in plain words:

```
node "${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" preview --session ${CLAUDE_SESSION_ID}
```

Show the user the product summary, tech summary, files and topics from the output. This asks the model to write a summary, so it can take up to a minute.
