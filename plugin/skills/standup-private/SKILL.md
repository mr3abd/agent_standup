---
name: standup-private
description: Keep this session out of the team stand-up and delete anything it already sent. Use when the user says not to sync, record or share this session, wants it removed from the stand-up, or pasted something sensitive.
allowed-tools: Bash(node *)
---

Run this command and tell the user what it printed, in plain words:

```
node "${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" private --session ${CLAUDE_SESSION_ID}
```

Tell the user what was removed. If the output says a real secret may have been sent, repeat the advice to rotate it.
