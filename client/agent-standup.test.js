// Run with: node --test client/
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
