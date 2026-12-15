---
name: standup-connect
description: Connect this machine to the team's Agent Stand-Up server. Use when the user wants to set up, connect or reconnect Agent Stand-Up.
argument-hint: "<server url>"
allowed-tools: Bash(node *)
---

Run this command and tell the user what it printed, in plain words:

```
node "${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" connect --url $ARGUMENTS --plugin
```

Show the user the link and the code exactly as printed and ask them to approve it in their browser. When they say they have, run the second command below and report its result. If it says it is still waiting, ask again and re-run it.

```
node "${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" connect --finish
```

If the user gave no server address, ask for it first (it is the address of their Agent Stand-Up web page).
