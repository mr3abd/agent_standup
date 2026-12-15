# Adding a coding agent

Agent Stand-Up reads sessions through adapters in `plugin/client/agent-standup.js`. Claude Code is the
only one today. An adapter is a plain object with three functions:

```js
const myAgent = {
  kind: "my_agent",

  // Paths (or any handles) of sessions changed since the given time in milliseconds.
  listSessions(sinceMs) { return [] },

  // One session, split by local calendar day. For each day:
  //   date           "2026-03-10" in the machine's timezone
  //   cwd            the directory the agent worked in (used to find the git repository)
  //   branch         git branch, if the agent records it
  //   lastTimestamp  timestamp of the last message that day (used to skip unchanged sessions)
  //   prompts        number of developer messages
  //   files          Set of absolute paths the agent edited
  //   parts          condensed log lines: "DEVELOPER: ...", "AGENT: ...", "AGENT edited <path>"
  //   prUrl          pull request URL if one appears in the session
  readSession(handle) { return { sessionId: "...", days: [] } },

  // Ask the agent itself to write the entry: takes the prompt, returns the model's text.
  // Run it without tools and without saving a session, and set AGENT_STANDUP_INTERNAL=1
  // in its environment so hooks installed by this client do not recurse.
  summarize(prompt, model) { return "{...}" },
};
```

Add it to the `ADAPTERS` array. Everything after that is shared: repository allow-listing,
redaction, the summary prompt, pushing, and state.

Three more places to touch:

1. `Agent::KINDS` in `app/models/agent.rb`, so the agent type can be chosen in the UI.
2. `connect` and `disconnect` in the client, if the agent has its own hook or MCP configuration.
3. A test that feeds a sample session file to `readSession`.

If an agent has no readable session files, it can still take part: `POST /api/v1/compacts` and
the `announce_work` MCP tool accept entries from anything that holds an agent token.
