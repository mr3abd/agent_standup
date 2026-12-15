// Run with: node --test plugin/client/
"use strict";

const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const os = require("os");
const path = require("path");

// The client keeps everything under the home folder, so give it a throwaway one before loading it.
const home = fs.mkdtempSync(path.join(os.tmpdir(), "agent-standup-test-"));
process.env.HOME = home;
process.env.USERPROFILE = home;
const client = require("./agent-standup.js");

const MINUTE = 60 * 1000;
const settingsFile = path.join(home, ".claude", "settings.json");
const readSettings = () => JSON.parse(fs.readFileSync(settingsFile, "utf8"));

test("a long session syncs at most once per interval", () => {
  const start = Date.now();
  assert.equal(client.dueForStopSync("s1", 30, start), true, "first finished turn syncs");
  assert.equal(client.dueForStopSync("s1", 30, start + 5 * MINUTE), false, "too soon");
  assert.equal(client.dueForStopSync("s1", 30, start + 29 * MINUTE), false, "still too soon");
  assert.equal(client.dueForStopSync("s1", 30, start + 31 * MINUTE), true, "interval passed");
  assert.equal(client.dueForStopSync("s1", 30, start + 40 * MINUTE), false, "the interval restarts from the last sync");
});

test("each session has its own interval", () => {
  const start = Date.now();
  assert.equal(client.dueForStopSync("a", 30, start), true);
  assert.equal(client.dueForStopSync("b", 30, start + MINUTE), true);
  assert.equal(client.dueForStopSync("a", 30, start + 2 * MINUTE), false);
});

test("mid-session syncs can be turned off or re-timed in the config", () => {
  assert.equal(client.stopSyncMinutes({}), 30);
  assert.equal(client.stopSyncMinutes({ stopSyncMinutes: 10 }), 10);
  assert.equal(client.stopSyncMinutes({ stopSyncMinutes: 0 }), 0);
  assert.equal(client.stopSyncMinutes({ stopSyncMinutes: "nonsense" }), 30);
  assert.equal(client.stopSyncMinutes({ stopSyncMinutes: -5 }), 30);
  assert.equal(client.dueForStopSync("off", 0), false);
});

test("connect adds the three hooks once and keeps the developer's own hooks", () => {
  fs.mkdirSync(path.dirname(settingsFile), { recursive: true });
  const own = { hooks: [{ type: "command", command: "echo mine" }] };
  fs.writeFileSync(settingsFile, JSON.stringify({ theme: "dark", hooks: { Stop: [own], PreToolUse: [own] } }));

  client.installHooks();
  client.installHooks();
  const settings = readSettings();
  const ours = (name) => settings.hooks[name].flatMap((group) => group.hooks).filter((hook) => hook.command.includes("agent-standup.js"));

  assert.equal(settings.theme, "dark");
  for (const [name, event] of [["SessionStart", "session-start"], ["SessionEnd", "session-end"], ["Stop", "stop"]]) {
    assert.equal(ours(name).length, 1, `${name} is installed exactly once`);
    assert.ok(ours(name)[0].command.endsWith(`hook ${event}`));
  }
  assert.equal(settings.hooks.Stop.length, 2, "the developer's own Stop hook is still there");
  assert.deepEqual(settings.hooks.PreToolUse, [own]);
  assert.ok(fs.existsSync(settingsFile + ".agent-standup.bak"), "a backup of the original settings is kept");
});

test("disconnect removes only our hooks", () => {
  client.installHooks(true);
  const settings = readSettings();

  assert.deepEqual(Object.keys(settings.hooks).sort(), ["PreToolUse", "Stop"]);
  assert.equal(JSON.stringify(settings).includes("agent-standup.js"), false);
});

test("a private session is remembered locally before the server hears about it", () => {
  assert.equal(client.isPrivate("p1"), false);
  client.markPrivate("p1", "/work/app");

  assert.equal(client.isPrivate("p1"), true);
  assert.equal(client.readPrivate().p1.server, false, "the server still has to be told");
  assert.equal(client.isPrivate("p2"), false);
});

test("the current session is the most recently active one in this folder", () => {
  const here = fs.mkdtempSync(path.join(os.tmpdir(), "agent-standup-project-"));
  const now = Date.now();
  client.noteSeen("older", here, now - 60 * MINUTE);
  client.noteSeen("current", here, now - MINUTE);
  client.noteSeen("elsewhere", os.tmpdir(), now);

  assert.deepEqual(client.sessionsIn(here).map((session) => session.id), ["current", "older"]);
});

test("remotes and secrets", () => {
  assert.equal(client.normalizeRemote("git@github.com:Acme/App.git"), "github.com/acme/app");
  assert.equal(client.normalizeRemote("https://user:pw@github.com/acme/app.git/"), "github.com/acme/app");
  assert.equal(client.redact("password=hunter2secret and ghp_abcdefghijklmnopqrstuvwxyz0123"), "password=[redacted] and [redacted]");
});

test("init-repo writes hooks, the script and the MCP server into the repository, without the token", () => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "agent-standup-repo-"));
  const run = (...args) => require("child_process").spawnSync("git", args, { cwd: repo, encoding: "utf8" });
  run("init", "-q");
  run("config", "user.email", "omar@example.com");
  fs.mkdirSync(path.join(repo, ".claude"));
  fs.writeFileSync(path.join(repo, ".claude", "settings.json"), JSON.stringify({ permissions: { deny: ["Read(.env)"] } }));
  fs.writeFileSync(path.join(repo, ".mcp.json"), JSON.stringify({ mcpServers: { other: { type: "http", url: "https://example.com/mcp" } } }));

  client.initRepo({ url: "https://standup.example.com/", dir: repo });
  client.initRepo({ url: "https://standup.example.com/", dir: repo });

  const settings = JSON.parse(fs.readFileSync(path.join(repo, ".claude", "settings.json"), "utf8"));
  assert.deepEqual(settings.permissions, { deny: ["Read(.env)"] });
  for (const [name, event] of [["SessionStart", "session-start"], ["SessionEnd", "session-end"], ["Stop", "stop"]]) {
    assert.equal(settings.hooks[name].length, 1, `${name} is added once`);
    assert.equal(settings.hooks[name][0].hooks[0].command, `node "$CLAUDE_PROJECT_DIR/.claude/agent-standup/agent-standup.js" hook ${event} --repo`);
  }
  assert.ok(fs.existsSync(path.join(repo, ".claude", "agent-standup", "agent-standup.js")));

  const mcp = JSON.parse(fs.readFileSync(path.join(repo, ".mcp.json"), "utf8"));
  assert.deepEqual(Object.keys(mcp.mcpServers).sort(), ["agent-standup-repo", "other"]);
  assert.equal(mcp.mcpServers["agent-standup-repo"].headers.Authorization, "Bearer ${AGENT_STANDUP_REPO_TOKEN:-}");

  const written = ["settings.json", "agent-standup/config.json"].map((file) => fs.readFileSync(path.join(repo, ".claude", file), "utf8")).join("");
  assert.equal(/asr_|asu_/.test(written), false, "no token in committed files");

  // Without the token in the environment the hooks have nothing to work with.
  delete process.env.AGENT_STANDUP_REPO_TOKEN;
  delete process.env.CLAUDE_PROJECT_DIR;
  assert.equal(client.loadRepoConfig(repo), null);
  process.env.AGENT_STANDUP_REPO_TOKEN = "asr_test";
  assert.deepEqual(client.loadRepoConfig(repo), { url: "https://standup.example.com", token: "asr_test", email: "omar@example.com", model: "sonnet", stopSyncMinutes: undefined });
  process.env.AGENT_STANDUP_EMAIL = "other@example.com";
  assert.equal(client.loadRepoConfig(repo).email, "other@example.com");
  delete process.env.AGENT_STANDUP_REPO_TOKEN;
  delete process.env.AGENT_STANDUP_EMAIL;
});

test("pausing switches syncing off until unpaused or until the time runs out", () => {
  assert.equal(client.pausedUntil(), null);
  client.pause({});
  assert.equal(client.pausedUntil(), "", "paused with no end");
  client.unpause();
  assert.equal(client.pausedUntil(), null);

  client.pause({ hours: "2" });
  assert.ok(Date.parse(client.pausedUntil()) > Date.now() + 100 * MINUTE);
  assert.equal(client.pausedUntil(Date.now() + 3 * 60 * MINUTE), null, "the pause ends on its own");
  assert.equal(client.pausedUntil(), null, "and stays ended");
});

test("a session id from a slash command is used only when it is real", () => {
  assert.equal(client.namedSession({ session: "0b7c-real-id" }), "0b7c-real-id");
  for (const session of ["current", "", "  ", "${CLAUDE_SESSION_ID}", true, undefined]) {
    assert.equal(client.namedSession({ session }), null);
  }
});

test("the plugin's skills on disk match the list in the client", () => {
  const fresh = fs.mkdtempSync(path.join(os.tmpdir(), "agent-standup-skills-"));
  const names = client.writeSkills(fresh, "plugin");

  assert.deepEqual(names, client.SKILLS.map((skill) => skill.name));
  assert.deepEqual(fs.readdirSync(path.join(__dirname, "..", "skills")).sort(), [...names].sort(), "no stale skill folders");
  for (const name of names) {
    const committed = fs.readFileSync(path.join(__dirname, "..", "skills", name, "SKILL.md"), "utf8");
    assert.equal(committed, fs.readFileSync(path.join(fresh, name, "SKILL.md"), "utf8"), `${name}: run 'node plugin/client/agent-standup.js write-plugin-skills'`);
    assert.match(committed, /^---\nname: standup-[a-z]+\ndescription: .+\n/);
  }
});

test("repository skills run the committed script and leave out connect", () => {
  const fresh = fs.mkdtempSync(path.join(os.tmpdir(), "agent-standup-skills-"));
  const names = client.writeSkills(fresh, "repo");

  assert.equal(names.includes("standup-connect"), false);
  const body = fs.readFileSync(path.join(fresh, "standup-private", "SKILL.md"), "utf8");
  assert.match(body, /node "\$\(git rev-parse --show-toplevel\)\/\.claude\/agent-standup\/agent-standup\.js" private --session \$\{CLAUDE_SESSION_ID\}/);
});

test("the plugin manifest, marketplace and hooks are valid and point at the client", () => {
  const read = (file) => JSON.parse(fs.readFileSync(path.join(__dirname, "..", file), "utf8"));
  assert.equal(read(".claude-plugin/plugin.json").name, "agent-standup");
  assert.deepEqual(read("../.claude-plugin/marketplace.json").plugins.map((plugin) => [plugin.name, plugin.source]), [["agent-standup", "./plugin"]]);
  assert.ok(fs.existsSync(path.join(__dirname, "..", "client", "agent-standup.js")), "the client ships inside the plugin");
  const hooks = read("hooks/hooks.json").hooks;
  for (const [name, event] of [["SessionStart", "session-start"], ["SessionEnd", "session-end"], ["Stop", "stop"]]) {
    assert.equal(hooks[name][0].hooks[0].command, `node "\${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js" hook ${event}`);
  }
});

test("recognises the pull request in GitHub Actions, GitLab CI and Bitbucket Pipelines", () => {
  const event = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "agent-standup-event-")), "event.json");
  const pr = { number: 7, html_url: "https://github.com/acme/app/pull/7", title: "Add import", body: "Why", draft: true, merged: false, state: "open",
               user: { login: "omar-dev" }, head: { ref: "feature/import", sha: "h" }, base: { ref: "main", sha: "b" } };
  fs.writeFileSync(event, JSON.stringify({ pull_request: pr }));
  const github = client.pullRequestFromCi({ GITHUB_ACTIONS: "true", GITHUB_EVENT_PATH: event });
  assert.deepEqual([github.provider, github.number, github.state, github.author_login, github.source_branch, github.target_branch, github.base, github.head],
                   ["github", 7, "draft", "omar-dev", "feature/import", "main", "b", "h"]);
  fs.writeFileSync(event, JSON.stringify({ pull_request: { ...pr, draft: false, merged: true, state: "closed" } }));
  assert.equal(client.pullRequestFromCi({ GITHUB_ACTIONS: "true", GITHUB_EVENT_PATH: event }).state, "merged");
  fs.writeFileSync(event, JSON.stringify({ pull_request: { ...pr, draft: false, state: "closed" } }));
  assert.equal(client.pullRequestFromCi({ GITHUB_ACTIONS: "true", GITHUB_EVENT_PATH: event }).state, "closed");
  fs.writeFileSync(event, JSON.stringify({ ref: "refs/heads/main" }));
  assert.equal(client.pullRequestFromCi({ GITHUB_ACTIONS: "true", GITHUB_EVENT_PATH: event }), null, "a push is not a pull request");

  const gitlab = client.pullRequestFromCi({
    GITLAB_CI: "true", CI_MERGE_REQUEST_IID: "12", CI_MERGE_REQUEST_PROJECT_URL: "https://gitlab.com/acme/app", CI_MERGE_REQUEST_TITLE: "Add import",
    CI_MERGE_REQUEST_SOURCE_BRANCH_NAME: "feature/import", CI_MERGE_REQUEST_TARGET_BRANCH_NAME: "main", CI_MERGE_REQUEST_DIFF_BASE_SHA: "b",
    CI_COMMIT_SHA: "h", GITLAB_USER_EMAIL: "omar@example.com", GITLAB_USER_LOGIN: "omar", CI_MERGE_REQUEST_DRAFT: "false",
  });
  assert.deepEqual([gitlab.provider, gitlab.url, gitlab.state, gitlab.author_email], ["gitlab", "https://gitlab.com/acme/app/-/merge_requests/12", "open", "omar@example.com"]);

  const bitbucket = client.pullRequestFromCi({ BITBUCKET_PR_ID: "3", BITBUCKET_GIT_HTTP_ORIGIN: "https://bitbucket.org/acme/app", BITBUCKET_BRANCH: "feature/import",
                                               BITBUCKET_PR_DESTINATION_BRANCH: "main", BITBUCKET_COMMIT: "h" });
  assert.deepEqual([bitbucket.provider, bitbucket.url, bitbucket.target_branch], ["bitbucket", "https://bitbucket.org/acme/app/pull-requests/3", "main"]);

  assert.equal(client.pullRequestFromCi({}), null);
});

test("builds the pull request from git: author, commits, files and a redacted diff", () => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "agent-standup-pr-"));
  const run = (...args) => require("child_process").spawnSync("git", args, { cwd: repo, encoding: "utf8" });
  const commit = (file, content, message, email) => {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
    run("add", "-A");
    run("-c", `user.email=${email}`, "-c", "user.name=Dev", "commit", "-q", "-m", message);
  };
  run("init", "-q", "-b", "main");
  commit("README.md", "hello\n", "Start", "boss@example.com");
  run("checkout", "-q", "-b", "feature/import");
  commit("app/import.rb", "class Import\n  API_KEY = 'abc'\nend\n", "Add Import", "omar@example.com");
  commit("config/keys.rb", "password = \"hunter2secret\"\n", "Add keys", "omar@example.com");

  const pr = client.completePullRequest({ provider: "bitbucket", number: 3, url: "u", title: "", description: "", source_branch: "feature/import",
                                          target_branch: "main", state: "open", base: null, head: null }, repo);
  assert.equal(pr.author_email, "omar@example.com", "the person who wrote the commits");
  assert.deepEqual(pr.commits, ["Add keys", "Add Import"]);
  assert.equal(pr.title, "Add Import", "no title from this CI system, so the first commit names it");
  assert.deepEqual(pr.files, ["app/import.rb", "config/keys.rb"]);
  assert.match(pr.diff, /\+class Import/);
  assert.equal(pr.diff.includes("hunter2secret"), false, "secrets are redacted before the diff leaves CI");
  assert.equal(pr.number, "3");

  assert.throws(() => client.completePullRequest({ target_branch: "does-not-exist", source_branch: "x" }, repo), /full history/);
});
