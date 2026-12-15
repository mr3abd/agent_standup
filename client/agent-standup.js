#!/usr/bin/env node
// Agent Stand-Up client. Runs on each developer's machine, has no dependencies, needs Node 18+.
//
// It turns the day's coding-agent sessions into short stand-up entries and pushes them to the
// Agent Stand-Up server. Summaries are written locally by the developer's own agent: transcripts
// and code never leave this machine, and only repositories registered on the server are synced.
//
//   agent-standup.js connect --url https://standup.example.com --token asu_...
//   agent-standup.js sync [--dry-run] [--days 2] [--session <id>]
//   agent-standup.js private [--session <id>]   keep a session out of the stand-up, and remove what was sent
//   agent-standup.js resume [--session <id>]    let it be synced again
//   agent-standup.js briefing
//   agent-standup.js status
//   agent-standup.js disconnect
//
// Syncs happen on their own: when a session ends, when one starts (to catch up), and during a
// long session after a finished turn, at most once every 30 minutes per session.
// Start a session that must never be synced with: AGENT_STANDUP_PRIVATE=1 claude
"use strict";

const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawn, spawnSync } = require("child_process");

const HOME = path.join(os.homedir(), ".agent-standup");
const CONFIG = path.join(HOME, "config.json");
const STATE = path.join(HOME, "state.json");
const LOCK = path.join(HOME, "sync.lock");
const LOG = path.join(HOME, "sync.log");
const STOPS = path.join(HOME, "stop-syncs.json");
const PRIVATE = path.join(HOME, "private.json"); // sessions that must never be synced
const SEEN = path.join(HOME, "seen.json"); // sessions our hooks saw, to find "the current session"
const PRIVATE_ENV = "AGENT_STANDUP_PRIVATE";
const STOP_SYNC_MINUTES = 30; // default; override with "stopSyncMinutes" in config.json, 0 turns it off
const SELF = path.resolve(__filename);
const INTERNAL = "AGENT_STANDUP_INTERNAL"; // set while we run the agent ourselves, so our hooks do not recurse
const HOOK_MARK = "agent-standup.js";
const MCP_NAME = "agent-standup";

// ---------------------------------------------------------------------------------------------
// Small utilities

function readJson(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return fallback;
  }
}

function writeJson(file, value, mode) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(value, null, 2) + "\n", mode ? { mode } : undefined);
  if (mode) fs.chmodSync(file, mode);
}

function log(message) {
  try {
    fs.mkdirSync(HOME, { recursive: true });
    if (fs.existsSync(LOG) && fs.statSync(LOG).size > 512 * 1024) fs.renameSync(LOG, LOG + ".1");
    fs.appendFileSync(LOG, `${new Date().toISOString()} ${message}\n`);
  } catch {}
}

function parseArgs(argv) {
  const args = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (!arg.startsWith("--")) args._.push(arg);
    else if (i + 1 < argv.length && !argv[i + 1].startsWith("--")) args[arg.slice(2)] = argv[++i];
    else args[arg.slice(2)] = true;
  }
  return args;
}

function loadConfig() {
  const config = readJson(CONFIG, null);
  if (!config || !config.url || !config.token) {
    throw new Error("Not connected. Run: agent-standup.js connect --url <server> --token <token>");
  }
  return config;
}

async function api(config, method, route, body, timeoutMs = 20000) {
  const response = await fetch(config.url.replace(/\/+$/, "") + route, {
    method,
    headers: { Authorization: `Bearer ${config.token}`, "Content-Type": "application/json", Accept: "application/json" },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(timeoutMs),
  });
  const data = await response.json().catch(() => ({}));
  return { ok: response.ok, status: response.status, data };
}

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8", timeout: 5000 });
  return result.status === 0 ? result.stdout.trim() : "";
}

// Must match Repository.normalize_remote on the server:
// "git@github.com:Acme/App.git" and "https://github.com/acme/app" both become "github.com/acme/app".
function normalizeRemote(url) {
  let value = String(url || "").trim().toLowerCase();
  if (!value) return "";
  value = value.replace(/^[a-z+]+:\/\//, "").replace(/^[^@/]+@/, "");
  value = value.replace(/^([^/:]+):(\d+\/)?/, "$1/");
  return value.replace(/\/+$/, "").replace(/\.git$/, "");
}

function localDate(timestamp) {
  const date = new Date(timestamp);
  const pad = (number) => String(number).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

// ---------------------------------------------------------------------------------------------
// Privacy guard: applied to everything before it is sent anywhere.

const SECRET_PATTERNS = [
  /-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/g,
  /\b(sk|pk|rk)[-_](live|test|proj|ant|or)?[-_]?[A-Za-z0-9_-]{16,}\b/g,
  /\bgh[pousr]_[A-Za-z0-9]{20,}\b/g,
  /\bgithub_pat_[A-Za-z0-9_]{20,}\b/g,
  /\bxox[abprs]-[A-Za-z0-9-]{10,}\b/g,
  /\bAKIA[0-9A-Z]{16}\b/g,
  /\bAIza[0-9A-Za-z_-]{30,}\b/g,
  /\basu_[A-Za-z0-9]{20,}\b/g,
  /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/g,
  /\b[a-z][a-z0-9+.-]*:\/\/[^\s:@/]+:[^\s:@/]+@/gi,
];
const ASSIGNED_SECRET = /\b([A-Za-z0-9_-]*(?:password|passwd|secret|token|api[_-]?key|access[_-]?key|private[_-]?key)[A-Za-z0-9_-]*)(\s*[:=]\s*)(["']?)[^\s"',;]{6,}\3/gi;

function redact(text) {
  let value = String(text == null ? "" : text);
  for (const pattern of SECRET_PATTERNS) value = value.replace(pattern, "[redacted]");
  return value.replace(ASSIGNED_SECRET, "$1$2[redacted]");
}

// ---------------------------------------------------------------------------------------------
// Adapter: Claude Code. An adapter lists recent sessions and reads one session's work for one day.
// See ADAPTERS.md for how to add another agent.

const claudeCode = {
  kind: "claude_code",

  listSessions(sinceMs) {
    const root = path.join(os.homedir(), ".claude", "projects");
    const files = [];
    for (const project of safeReaddir(root)) {
      const dir = path.join(root, project);
      for (const name of safeReaddir(dir)) {
        if (!name.endsWith(".jsonl")) continue;
        const file = path.join(dir, name);
        try {
          if (fs.statSync(file).mtimeMs >= sinceMs) files.push(file);
        } catch {}
      }
    }
    return files;
  },

  // Returns one item per local day that has activity in this session file.
  readSession(file) {
    const days = new Map();
    let sessionId = path.basename(file, ".jsonl");
    const lines = fs.readFileSync(file, "utf8").split("\n");

    for (const line of lines) {
      if (!line) continue;
      let entry;
      try {
        entry = JSON.parse(line);
      } catch {
        continue;
      }
      if (entry.sessionId) sessionId = entry.sessionId;
      if (!entry.timestamp || entry.isSidechain || entry.isMeta) continue;
      if (entry.type !== "user" && entry.type !== "assistant") continue;

      const date = localDate(entry.timestamp);
      if (!days.has(date)) {
        days.set(date, { date, cwd: null, branch: null, lastTimestamp: null, prompts: 0, files: new Set(), parts: [], prUrl: null });
      }
      const day = days.get(date);
      day.lastTimestamp = entry.timestamp;
      if (entry.cwd) day.cwd = entry.cwd;
      if (entry.gitBranch) day.branch = entry.gitBranch;

      const content = entry.message && entry.message.content;
      const blocks = typeof content === "string" ? [{ type: "text", text: content }] : Array.isArray(content) ? content : [];
      for (const block of blocks) {
        if (block.type === "text" && block.text) {
          const text = cleanText(block.text);
          if (!text) continue;
          if (entry.type === "user") day.prompts += 1;
          day.parts.push(`${entry.type === "user" ? "DEVELOPER" : "AGENT"}: ${text.slice(0, 4000)}`);
        } else if (block.type === "tool_use") {
          const input = block.input || {};
          const edited = input.file_path || input.notebook_path;
          if (edited && /^(Edit|Write|MultiEdit|NotebookEdit)$/.test(block.name)) {
            day.files.add(edited);
            day.parts.push(`AGENT ${block.name === "Write" ? "wrote" : "edited"} ${edited}`);
          } else if (block.name === "Bash" && /\b(git (commit|push|merge|rebase)|gh pr)\b/.test(input.command || "")) {
            day.parts.push(`AGENT ran: ${String(input.command).slice(0, 300)}`);
          }
        } else if (block.type === "tool_result") {
          const text = typeof block.content === "string" ? block.content : JSON.stringify(block.content || "");
          const pr = text.match(/https?:\/\/[^\s"'\\]+\/(?:pull|merge_requests)\/\d+/);
          if (pr) day.prUrl = pr[0];
        }
      }
    }
    return { sessionId, days: [...days.values()] };
  },

  // Asks the developer's own Claude Code to write the stand-up entry. No tools, nothing saved to disk.
  summarize(prompt, model) {
    const args = ["-p", "--no-session-persistence", "--tools", "", "--output-format", "json"];
    if (model) args.push("--model", model);
    const result = spawnSync("claude", args, {
      input: prompt,
      cwd: HOME,
      encoding: "utf8",
      timeout: 240000,
      maxBuffer: 16 * 1024 * 1024,
      env: { ...process.env, [INTERNAL]: "1" },
    });
    if (result.error) throw new Error(`could not run claude: ${result.error.message}`);
    if (result.status !== 0) throw new Error(`claude exited with ${result.status}: ${String(result.stderr || result.stdout).slice(0, 300)}`);
    const envelope = JSON.parse(result.stdout);
    if (envelope.is_error) throw new Error(`claude reported an error: ${String(envelope.result).slice(0, 300)}`);
    return String(envelope.result || "");
  },
};

const ADAPTERS = [claudeCode];

function safeReaddir(dir) {
  try {
    return fs.readdirSync(dir);
  } catch {
    return [];
  }
}

function cleanText(text) {
  return String(text)
    .replace(/<system-reminder>[\s\S]*?<\/system-reminder>/g, "")
    .replace(/<(command-[a-z-]+|local-command-[a-z-]+|task-notification)>[\s\S]*?<\/\1>/g, "")
    .trim();
}

// ---------------------------------------------------------------------------------------------
// Compaction

const PROMPT = `You are writing one developer's entry for a daily stand-up between AI coding agents.
Other agents and a nightly job read these entries to detect duplicated or conflicting work across squads,
so name things precisely. Below is a condensed log of one coding session (developer prompts, agent replies,
files edited). Summarise the work of this session only.

Answer with one JSON object and nothing else:
{
  "product_summary": "1-3 sentences in product terms: what capability was worked on and for whom. No file names.",
  "tech_summary": "2-5 sentences: the concrete classes, modules, endpoints, tables or jobs that were added or changed, and the approach taken.",
  "artifacts": ["exact names of classes/modules, notable functions, endpoints like 'POST /imports', tables, background jobs; at most 20"],
  "topics": ["3-6 lowercase kebab-case tags for the capability, generic enough that someone building the same thing for a different model would choose the same ones, e.g. bulk-upload, permissions, csv-import"],
  "status": "done if the work looks finished (merged, pull request opened, or the developer said so), otherwise in_progress"
}

Rules:
- Never include secrets, credentials, personal or customer data, or code.
- Do not invent names: only list artifacts that appear in the log.
- If the session contains no real engineering work (only questions, chit-chat or setup), answer {"skip": true}.

Session log:
`;

const MAX_LOG_CHARS = 60000;

function buildLog(day) {
  let text = redact(day.parts.join("\n"));
  if (text.length > MAX_LOG_CHARS) {
    text = text.slice(0, 20000) + "\n[... middle of the session omitted ...]\n" + text.slice(-(MAX_LOG_CHARS - 20000));
  }
  return text;
}

function parseSummary(text) {
  const match = String(text).match(/\{[\s\S]*\}/);
  if (!match) throw new Error("the agent did not return JSON");
  return JSON.parse(match[0]);
}

function strings(value, limit) {
  return (Array.isArray(value) ? value : [])
    .filter((item) => typeof item === "string" && item.trim())
    .map((item) => redact(item.trim()).slice(0, 200))
    .slice(0, limit);
}

function relativeFiles(files, root) {
  const result = [];
  for (const file of files) {
    const relative = root ? path.relative(root, file) : file;
    // Files outside the repository (temp files, other projects) are not part of this work.
    if (!relative || relative.startsWith("..") || path.isAbsolute(relative)) continue;
    result.push(relative.split(path.sep).join("/"));
  }
  return [...new Set(result)].slice(0, 200);
}

const repoCache = new Map();
function repoFor(cwd) {
  if (!cwd) return null;
  if (!repoCache.has(cwd)) {
    const exists = fs.existsSync(cwd);
    const root = exists ? git(cwd, "rev-parse", "--show-toplevel") : "";
    const remote = root ? git(cwd, "remote", "get-url", "origin") : "";
    repoCache.set(cwd, root && remote ? { root, remote, normalized: normalizeRemote(remote) } : null);
  }
  return repoCache.get(cwd);
}

// ---------------------------------------------------------------------------------------------
// Commands

async function sync(args) {
  const config = loadConfig();
  const dryRun = Boolean(args["dry-run"]);
  const days = Math.max(1, parseInt(args.days || "2", 10) || 2);
  const onlySession = typeof args.session === "string" ? args.session : null;
  const say = (message) => (args.quiet ? log(message) : console.log(message));

  if (!dryRun && !acquireLock()) return say("Another sync is running.");
  try {
    const me = await api(config, "GET", "/api/v1/me");
    if (!me.ok) throw new Error(me.status === 401 ? "The server rejected this token (revoked?). Connect again." : `Server answered ${me.status}`);
    const registered = new Set(me.data.repositories || []);
    if (!dryRun) await pushPrivateMarks(config);
    const state = readJson(STATE, { synced: {} });
    const since = Date.now() - days * 24 * 60 * 60 * 1000;
    const earliest = localDate(since);
    let pushed = 0;

    for (const adapter of ADAPTERS) {
      for (const file of adapter.listSessions(since)) {
        const session = adapter.readSession(file);
        if (onlySession && session.sessionId !== onlySession) continue;
        if (isPrivate(session.sessionId)) {
          if (dryRun) console.log(`--- ${session.sessionId} is private: nothing would be sent ---`);
          continue;
        }

        for (const day of session.days) {
          if (day.date < earliest) continue;
          const key = `${session.sessionId}|${day.date}`;
          if (!dryRun && state.synced[key] === day.lastTimestamp) continue;
          // Too little to report: no edits and hardly any conversation.
          if (day.files.size === 0 && day.prompts < 3) continue;

          const repo = repoFor(day.cwd);
          if (!repo || !registered.has(repo.normalized)) continue;

          let summary;
          try {
            summary = parseSummary(adapter.summarize(PROMPT + buildLog(day), config.model));
          } catch (error) {
            say(`! ${key}: ${error.message}`);
            continue;
          }
          if (summary.skip) {
            state.synced[key] = day.lastTimestamp;
            continue;
          }

          const compact = {
            session_id: session.sessionId,
            work_date: day.date,
            repository_remote: repo.remote.replace(/\/\/[^@/]*@/, "//"),
            branch: day.branch || git(repo.root, "rev-parse", "--abbrev-ref", "HEAD"),
            kind: "worked",
            status: summary.status === "done" ? "done" : "in_progress",
            product_summary: redact(summary.product_summary || "").slice(0, 4000),
            tech_summary: redact(summary.tech_summary || "").slice(0, 6000),
            artifacts: strings(summary.artifacts, 30),
            topics: strings(summary.topics, 8),
            files: relativeFiles(day.files, repo.root),
            pr_url: day.prUrl || null,
          };

          if (dryRun) {
            console.log(`--- would send for ${key} (${repo.normalized}) ---`);
            console.log(JSON.stringify(compact, null, 2));
            continue;
          }

          // The summary took a while to write: the session may have been marked private meanwhile.
          if (isPrivate(session.sessionId)) continue;
          const response = await api(config, "POST", "/api/v1/compacts", compact);
          if (isPrivate(session.sessionId)) {
            await pushPrivateMarks(config, true);
          } else if (response.ok) {
            pushed += 1;
            state.synced[key] = day.lastTimestamp;
            say(`Synced ${day.date} ${repo.normalized} @ ${compact.branch}`);
          } else if (response.data.error === "session_private") {
            // Marked private from another machine: remember it here so it is not summarised again.
            const marks = readPrivate();
            marks[session.sessionId] = { at: new Date().toISOString(), cwd: day.cwd, server: true };
            writeJson(PRIVATE, marks);
          } else {
            say(`! ${key}: server answered ${response.status} ${response.data.message || ""}`);
          }
        }
      }
    }

    if (!dryRun) {
      pruneState(state);
      writeJson(STATE, state);
    }
    say(dryRun ? "Dry run finished. Nothing was sent." : `Sync finished: ${pushed} ${pushed === 1 ? "entry" : "entries"} sent.`);
  } finally {
    if (!dryRun) releaseLock();
  }
}

function pruneState(state) {
  const cutoff = localDate(Date.now() - 30 * 24 * 60 * 60 * 1000);
  for (const key of Object.keys(state.synced)) {
    if (key.split("|")[1] < cutoff) delete state.synced[key];
  }
}

function acquireLock() {
  fs.mkdirSync(HOME, { recursive: true });
  try {
    if (Date.now() - fs.statSync(LOCK).mtimeMs < 10 * 60 * 1000) return false;
    fs.unlinkSync(LOCK);
  } catch {}
  try {
    fs.writeFileSync(LOCK, String(process.pid), { flag: "wx" });
    return true;
  } catch {
    return false;
  }
}

function releaseLock() {
  try {
    fs.unlinkSync(LOCK);
  } catch {}
}

async function briefing(cwd) {
  const config = loadConfig();
  const repo = repoFor(cwd || process.cwd());
  if (!repo) return "";
  const branch = git(repo.root, "rev-parse", "--abbrev-ref", "HEAD");
  const query = new URLSearchParams({ repository_remote: repo.remote, branch }).toString();
  const response = await api(config, "GET", `/api/v1/briefing?${query}`, null, 4000);
  return response.ok ? String(response.data.text || "") : "";
}

function syncInBackground(extra = []) {
  const child = spawn(process.execPath, [SELF, "sync", "--quiet", ...extra], { detached: true, stdio: "ignore", env: process.env });
  child.unref();
}

function readStdin() {
  try {
    return process.stdin.isTTY ? "" : fs.readFileSync(0, "utf8");
  } catch {
    return "";
  }
}

// Hooks must never break or slow down the developer's session: every failure is swallowed.
async function hook(event) {
  if (process.env[INTERNAL]) return;
  const input = safeParse(readStdin());
  if (input.session_id) {
    noteSeen(input.session_id, input.cwd);
    if (process.env[PRIVATE_ENV] && !isPrivate(input.session_id)) markPrivate(input.session_id, input.cwd);
    if (isPrivate(input.session_id)) {
      // Nothing from this session is sent. Still tell the server if it does not know yet.
      if (readPrivate()[input.session_id].server !== true) syncInBackground(["--session", input.session_id]);
      if (event !== "session-start") return;
    }
  }

  if (event === "session-end") {
    syncInBackground(input.session_id ? ["--session", input.session_id] : []);
  } else if (event === "stop") {
    // A session can stay open for days. After a finished turn, sync it now and then so its work
    // reaches tonight's stand-up without waiting for the session to close.
    const minutes = stopSyncMinutes(readJson(CONFIG, {}));
    if (input.session_id && dueForStopSync(input.session_id, minutes)) syncInBackground(["--session", input.session_id]);
  } else if (event === "session-start") {
    syncInBackground();
    const text = await briefing(input.cwd).catch(() => "");
    if (text) process.stdout.write(text + "\n");
  }
}

// ---------------------------------------------------------------------------------------------
// Private sessions: never synced, and whatever was already sent is removed from the server.

function readPrivate() {
  return readJson(PRIVATE, {});
}

function isPrivate(sessionId) {
  return Boolean(readPrivate()[sessionId]);
}

// The local mark is what stops the sync, so it is written first and never depends on the network.
function markPrivate(sessionId, cwd) {
  const marks = readPrivate();
  marks[sessionId] = { at: new Date().toISOString(), cwd: cwd || null, server: false };
  writeJson(PRIVATE, marks);
}

// Tells the server about marks it has not confirmed, which also removes entries already sent.
// With "again", confirmed marks are sent too: used when an entry may have slipped through.
async function pushPrivateMarks(config, again = false) {
  const results = {};
  for (const [sessionId, mark] of Object.entries(readPrivate())) {
    if (mark.server === true && !again) continue;
    const response = await api(config, "POST", "/api/v1/private_sessions", { session_id: sessionId }).catch(() => null);
    if (!response || !response.ok) continue;
    results[sessionId] = response.data;
    const marks = readPrivate();
    if (marks[sessionId]) {
      marks[sessionId].server = true;
      writeJson(PRIVATE, marks);
    }
  }
  return results;
}

function noteSeen(sessionId, cwd, now = Date.now()) {
  const seen = readJson(SEEN, {});
  seen[sessionId] = { at: now, cwd: cwd || (seen[sessionId] && seen[sessionId].cwd) || null };
  for (const id of Object.keys(seen)) {
    if (now - seen[id].at > 14 * 24 * 60 * 60 * 1000) delete seen[id];
  }
  writeJson(SEEN, seen);
}

function sameProject(a, b) {
  if (!a || !b) return false;
  if (path.resolve(a) === path.resolve(b)) return true;
  const [first, second] = [repoFor(a), repoFor(b)];
  return Boolean(first && second && first.root === second.root);
}

// Sessions that worked in this folder (or its repository), most recently active first.
function sessionsIn(cwd, now = Date.now()) {
  const found = new Map();
  const add = (id, at, where) => {
    if (sameProject(where, cwd) && (!found.has(id) || found.get(id).at < at)) found.set(id, { id, at, cwd: where });
  };
  for (const [id, entry] of Object.entries(readJson(SEEN, {}))) add(id, entry.at, entry.cwd);
  for (const adapter of ADAPTERS) {
    const files = adapter.listSessions(now - 14 * 24 * 60 * 60 * 1000).map((file) => ({ file, at: fs.statSync(file).mtimeMs }));
    for (const { file, at } of files.sort((a, b) => b.at - a.at).slice(0, 200)) {
      const session = adapter.readSession(file);
      const day = [...session.days].reverse().find((item) => item.cwd);
      if (day) add(session.sessionId, at, day.cwd);
    }
  }
  return [...found.values()].sort((a, b) => b.at - a.at);
}

function ago(at, now = Date.now()) {
  const minutes = Math.max(0, Math.round((now - at) / 60000));
  if (minutes < 1) return "just now";
  if (minutes < 90) return `${minutes} min ago`;
  return minutes < 48 * 60 ? `${Math.round(minutes / 60)} hours ago` : `${Math.round(minutes / 1440)} days ago`;
}

function pickSession(args, cwd) {
  if (typeof args.session === "string") return { id: args.session, cwd: null, others: [] };
  const sessions = sessionsIn(cwd);
  if (!sessions.length) throw new Error(`No coding-agent session found for ${cwd}. Pass --session <id>.`);
  return { ...sessions[0], others: sessions.slice(1).filter((item) => Date.now() - item.at < 6 * 60 * 60 * 1000) };
}

async function makePrivate(args) {
  const cwd = process.cwd();
  const session = pickSession(args, cwd);
  markPrivate(session.id, session.cwd || cwd);
  console.log(`Session ${session.id} is now private${session.at ? ` (last active ${ago(session.at)})` : ""}. It will not be synced.`);

  const config = readJson(CONFIG, null);
  const result = config && config.url ? (await pushPrivateMarks(config, true))[session.id] : null;
  if (result) {
    const removed = result.entries_removed
      ? `${result.entries_removed} ${result.entries_removed === 1 ? "entry" : "entries"} already sent ${result.entries_removed === 1 ? "was" : "were"} removed from the server` +
        (result.alerts_removed ? `, with ${result.alerts_removed} ${result.alerts_removed === 1 ? "alert" : "alerts"} raised from them.` : ".")
      : "Nothing from it was on the server.";
    console.log(removed);
    if (result.entries_removed) {
      console.log("A notification already sent to a webhook cannot be taken back. If a real secret was in an entry, rotate it.");
    }
  } else {
    console.log("! The server could not be reached. The session stays private here, and the server is told on the next sync.");
    process.exitCode = 1;
  }

  for (const other of session.others) {
    console.log(`  Also active in this project: ${other.id} (${ago(other.at)}). If you meant that one: private --session ${other.id}`);
  }
  console.log(`Undo with: node ${SELF} resume --session ${session.id}`);
}

async function resume(args) {
  const marks = readPrivate();
  let sessionId = typeof args.session === "string" ? args.session : null;
  if (!sessionId) {
    const here = sessionsIn(process.cwd()).find((item) => marks[item.id]);
    const all = Object.keys(marks);
    sessionId = here ? here.id : all.length === 1 ? all[0] : null;
  }
  if (!sessionId || !marks[sessionId]) {
    const list = Object.keys(marks);
    throw new Error(list.length ? `Which session? Private sessions: ${list.join(", ")}. Pass --session <id>.` : "No session is private.");
  }

  const response = await api(loadConfig(), "DELETE", `/api/v1/private_sessions?session_id=${encodeURIComponent(sessionId)}`).catch(() => null);
  if (!response || !response.ok) throw new Error("The server could not be reached, so the session is still private. Try again.");

  delete marks[sessionId];
  writeJson(PRIVATE, marks);
  // Forget what was synced before, so the whole session is summarised and sent again.
  const state = readJson(STATE, { synced: {} });
  for (const key of Object.keys(state.synced)) {
    if (key.startsWith(`${sessionId}|`)) delete state.synced[key];
  }
  writeJson(STATE, state);
  const stops = readJson(STOPS, {});
  delete stops[sessionId];
  writeJson(STOPS, stops);

  console.log(`Session ${sessionId} will be synced again, including the work done while it was private.`);
  console.log(`It goes out with the next sync. To send it now: node ${SELF} sync --session ${sessionId}`);
}

function stopSyncMinutes(config) {
  const value = Number(config && config.stopSyncMinutes);
  return Number.isFinite(value) && value >= 0 ? value : STOP_SYNC_MINUTES;
}

// True at most once per interval for each session. No network and no agent call: this runs after
// every turn, so it has to cost nothing when it is not time yet.
function dueForStopSync(sessionId, minutes, now = Date.now()) {
  if (!minutes) return false;
  const stops = readJson(STOPS, {});
  if (now - (stops[sessionId] || 0) < minutes * 60 * 1000) return false;

  stops[sessionId] = now;
  for (const id of Object.keys(stops)) {
    if (now - stops[id] > 7 * 24 * 60 * 60 * 1000) delete stops[id];
  }
  writeJson(STOPS, stops);
  return true;
}

function safeParse(text) {
  try {
    return JSON.parse(text) || {};
  } catch {
    return {};
  }
}

// ---------------------------------------------------------------------------------------------
// Connect / disconnect

function claudeSettingsPath() {
  return path.join(os.homedir(), ".claude", "settings.json");
}

function withoutOurHooks(groups) {
  return (Array.isArray(groups) ? groups : [])
    .map((group) => ({ ...group, hooks: (group.hooks || []).filter((item) => !String(item.command || "").includes(HOOK_MARK)) }))
    .filter((group) => group.hooks.length > 0);
}

function installHooks(remove = false) {
  const file = claudeSettingsPath();
  let settings = {};
  if (fs.existsSync(file)) {
    try {
      settings = JSON.parse(fs.readFileSync(file, "utf8"));
    } catch {
      throw new Error(`${file} is not valid JSON. Fix it and run connect again; nothing was changed.`);
    }
    const backup = file + ".agent-standup.bak";
    if (!fs.existsSync(backup)) fs.copyFileSync(file, backup);
  }
  settings.hooks = settings.hooks || {};
  const command = (event) => `"${process.execPath}" "${path.join(HOME, "agent-standup.js")}" hook ${event}`;
  for (const [name, event] of [["SessionStart", "session-start"], ["SessionEnd", "session-end"], ["Stop", "stop"]]) {
    const groups = withoutOurHooks(settings.hooks[name]);
    if (!remove) groups.push({ hooks: [{ type: "command", command: command(event), timeout: 10 }] });
    if (groups.length) settings.hooks[name] = groups;
    else delete settings.hooks[name];
  }
  if (Object.keys(settings.hooks).length === 0) delete settings.hooks;
  writeJson(file, settings);
}

function registerMcp(config, remove = false) {
  const options = { encoding: "utf8", timeout: 30000, env: { ...process.env, [INTERNAL]: "1" } };
  spawnSync("claude", ["mcp", "remove", "--scope", "user", MCP_NAME], options);
  if (remove) return true;
  const result = spawnSync(
    "claude",
    ["mcp", "add", "--transport", "http", "--scope", "user", MCP_NAME, `${config.url}/mcp`, "--header", `Authorization: Bearer ${config.token}`],
    options
  );
  return !result.error && result.status === 0;
}

async function connect(args) {
  if (typeof args.url !== "string" || typeof args.token !== "string") throw new Error("Usage: connect --url <server> --token <token>");
  const config = { url: args.url.replace(/\/+$/, ""), token: args.token, model: typeof args.model === "string" ? args.model : "sonnet" };

  const me = await api(config, "GET", "/api/v1/me");
  if (!me.ok) throw new Error(me.status === 401 ? "The server rejected this token." : `Could not reach ${config.url} (status ${me.status}).`);

  if (__dirname !== HOME) {
    fs.mkdirSync(HOME, { recursive: true });
    fs.copyFileSync(SELF, path.join(HOME, "agent-standup.js"));
  }
  writeJson(CONFIG, config, 0o600);
  installHooks();
  const mcp = registerMcp(config);

  console.log(`Connected as ${me.data.user.name}${me.data.user.squad ? ` (${me.data.user.squad})` : ""} to ${me.data.company || config.url}.`);
  console.log(`  Agent: ${me.data.agent.name}`);
  console.log(`  Hooks: added to ${claudeSettingsPath()}`);
  console.log(mcp ? `  MCP:   "${MCP_NAME}" server registered` : `  MCP:   could not register automatically. Run: claude mcp add --transport http --scope user ${MCP_NAME} ${config.url}/mcp --header "Authorization: Bearer <token>"`);
  const repositories = me.data.repositories || [];
  console.log(repositories.length ? `  Synced repositories: ${repositories.join(", ")}` : "  No repositories are registered on the server yet, so nothing will sync. Ask an admin to add one.");
  console.log("\nYour work is summarised when a Claude Code session ends, and about every 30 minutes during a long one.");
  console.log("Preview what would be sent with:");
  console.log(`  node ${path.join(HOME, "agent-standup.js")} sync --dry-run`);
}

async function status() {
  const config = loadConfig();
  const me = await api(config, "GET", "/api/v1/me");
  if (!me.ok) return console.log(`Server ${config.url} answered ${me.status}. The token may be revoked.`);
  const state = readJson(STATE, { synced: {} });
  console.log(`Connected to ${config.url} as ${me.data.user.name} (${me.data.agent.name}).`);
  console.log(`Registered repositories: ${(me.data.repositories || []).join(", ") || "none"}`);
  console.log(`Session-days synced from this machine (last 30 days): ${Object.keys(state.synced).length}`);
  const marks = readPrivate();
  for (const [id, mark] of Object.entries(marks)) {
    console.log(`Private session: ${id}${mark.cwd ? ` (${mark.cwd})` : ""}${mark.server === true ? "" : " - server not told yet"}`);
  }
  console.log(`Log: ${LOG}`);
}

function disconnect() {
  const config = readJson(CONFIG, null);
  installHooks(true);
  if (config) registerMcp(config, true);
  for (const file of [CONFIG, STATE, LOCK, STOPS]) {
    try {
      fs.unlinkSync(file);
    } catch {}
  }
  // private.json is kept on purpose: connecting again must not sync a session that was marked private.
  console.log("Disconnected: hooks, MCP server and local configuration removed. Revoke the token on the server as well.");
}

async function main() {
  const [command, ...rest] = process.argv.slice(2);
  const args = parseArgs(rest);
  switch (command) {
    case "connect":
      return connect(args);
    case "sync":
      return sync(args);
    case "private":
      return makePrivate(args);
    case "resume":
      return resume(args);
    case "briefing":
      return console.log((await briefing(process.cwd())) || "Nothing to report.");
    case "status":
      return status();
    case "disconnect":
      return disconnect();
    case "hook":
      return hook(args._[0]).catch((error) => log(`hook ${args._[0]} failed: ${error.message}`));
    default:
      console.log("Usage: agent-standup.js <connect|sync|private|resume|briefing|status|disconnect>  (see the top of this file)");
  }
}

if (require.main === module) {
  main().catch((error) => {
    log(`error: ${error.message}`);
    console.error(error.message);
    process.exitCode = 1;
  });
}

module.exports = { normalizeRemote, redact, localDate, relativeFiles, parseSummary, claudeCode, dueForStopSync, stopSyncMinutes, installHooks, markPrivate, isPrivate, readPrivate, noteSeen, sessionsIn };
