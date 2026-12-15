#!/usr/bin/env node
// Agent Stand-Up client. Runs on each developer's machine, has no dependencies, needs Node 18+.
//
// It turns the day's coding-agent sessions into short stand-up entries and pushes them to the
// Agent Stand-Up server. Summaries are written locally by the developer's own agent: transcripts
// and code never leave this machine, and only repositories registered on the server are synced.
//
//   agent-standup.js connect --url https://standup.example.com   approve in the browser, no token to copy
//   agent-standup.js connect --url https://standup.example.com --token asu_...
//   agent-standup.js sync [--dry-run] [--days 2] [--session <id>]
//   agent-standup.js private [--session <id>]   keep a session out of the stand-up, and remove what was sent
//   agent-standup.js resume [--session <id>]    let it be synced again
//   agent-standup.js pause [--hours N] | unpause  stop all syncing on this machine for a while
//   agent-standup.js preview                    show what would be sent for the current session
//   agent-standup.js init-repo --url <server>   repo mode: hooks committed to the repository, for cloud sessions
//   agent-standup.js pr                         in CI: send the current pull request (GitHub, GitLab, Bitbucket)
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
const PAUSE = path.join(HOME, "paused.json"); // syncing is switched off on this machine
const PAIRING = path.join(HOME, "pairing.json"); // a connect that is waiting for approval in the browser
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

// Repo mode: the hooks and this script are committed to the repository, the token comes from the
// environment and the developer is recognised by their git email. Used where nothing can be
// installed in the developer's home folder, such as cloud sessions.
const REPO_DIR = path.join(".claude", "agent-standup");
const REPO_TOKEN_ENV = "AGENT_STANDUP_REPO_TOKEN";
const EMAIL_ENV = "AGENT_STANDUP_EMAIL";
let repoConfig = null;

function loadRepoConfig(cwd) {
  const start = process.env.CLAUDE_PROJECT_DIR || cwd || process.cwd();
  const root = fs.existsSync(path.join(start, REPO_DIR, "config.json")) ? start : git(start, "rev-parse", "--show-toplevel");
  const committed = root ? readJson(path.join(root, REPO_DIR, "config.json"), null) : null;
  const token = process.env[REPO_TOKEN_ENV];
  if (!committed || !committed.url || !token) return null;
  const email = process.env[EMAIL_ENV] || git(root, "config", "user.email");
  return { url: String(committed.url).replace(/\/+$/, ""), token, email, model: committed.model || "sonnet", stopSyncMinutes: committed.stopSyncMinutes };
}

function loadConfig() {
  if (repoConfig) return repoConfig;
  const config = readJson(CONFIG, null);
  if (!config || !config.url || !config.token) {
    throw new Error("Not connected. Run: agent-standup.js connect --url <server> --token <token>");
  }
  return config;
}

async function api(config, method, route, body, timeoutMs = 20000) {
  const response = await fetch(config.url.replace(/\/+$/, "") + route, {
    method,
    headers: {
      Authorization: `Bearer ${config.token}`,
      "Content-Type": "application/json",
      Accept: "application/json",
      ...(config.email ? { "X-Agent-Standup-Email": config.email } : {}),
    },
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
          const pr = text.match(/https?:\/\/[^\s"'\\]+\/(?:pull|merge_requests|pull-requests)\/\d+/);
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
  // A hook can name the transcript itself, so nothing depends on where the agent keeps its sessions.
  const transcript = typeof args.transcript === "string" && fs.existsSync(args.transcript) ? args.transcript : null;
  const say = (message) => (args.quiet ? log(message) : console.log(message));

  if (!dryRun && pausedUntil() !== null) return say("Syncing is paused. Run 'unpause' to continue.");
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
      for (const file of transcript ? [transcript] : adapter.listSessions(since)) {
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
      state.lastSyncAt = new Date().toISOString();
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
  if (pausedUntil() !== null) return;
  if (repoConfig) extra = [...extra, "--repo"];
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
async function hook(event, args = {}) {
  if (process.env[INTERNAL]) return;
  const input = safeParse(readStdin());
  if (args.repo) {
    // A developer who connected their own agent on this machine is already covered by it.
    if (readJson(CONFIG, null)) return;
    repoConfig = loadRepoConfig(input.cwd);
    if (!repoConfig) return;
  } else if (!readJson(CONFIG, null)) {
    return; // installed but not connected yet
  }
  const one = input.session_id ? ["--session", input.session_id, ...(input.transcript_path ? ["--transcript", input.transcript_path] : [])] : [];
  if (input.session_id) {
    noteSeen(input.session_id, input.cwd);
    if (process.env[PRIVATE_ENV] && !isPrivate(input.session_id)) markPrivate(input.session_id, input.cwd);
    if (isPrivate(input.session_id)) {
      // Nothing from this session is sent. Still tell the server if it does not know yet.
      if (readPrivate()[input.session_id].server !== true) syncInBackground(one);
      if (event !== "session-start") return;
    }
  }

  if (event === "session-end") {
    // A cloud sandbox is thrown away when the session ends, so repo mode cannot leave the sync behind.
    if (repoConfig && one.length && pausedUntil() === null) await sync({ quiet: true, session: input.session_id, transcript: input.transcript_path });
    else syncInBackground(one);
  } else if (event === "stop") {
    // A session can stay open for days. After a finished turn, sync it now and then so its work
    // reaches tonight's stand-up without waiting for the session to close.
    const minutes = stopSyncMinutes(repoConfig || readJson(CONFIG, {}));
    if (input.session_id && dueForStopSync(input.session_id, minutes)) syncInBackground(one);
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

// A slash command passes the session id when the agent provides one. "current", an empty value or
// a placeholder that was not filled in all mean: work it out from recent activity in this folder.
function namedSession(args) {
  const value = typeof args.session === "string" ? args.session.trim() : "";
  return value && value !== "current" && !value.includes("$") ? value : null;
}

function pickSession(args, cwd) {
  const named = namedSession(args);
  if (named) return { id: named, cwd: null, others: [] };
  const sessions = sessionsIn(cwd);
  if (!sessions.length) throw new Error(`No coding-agent session found for ${cwd}. Pass --session <id>.`);
  return { ...sessions[0], others: sessions.slice(1).filter((item) => Date.now() - item.at < 6 * 60 * 60 * 1000) };
}

// Pausing switches every sync off on this machine. It only delays: work done while paused is
// sent by the catch-up sync after 'unpause'. To keep a session out for good, make it private.
function pausedUntil(now = Date.now()) {
  const pause = readJson(PAUSE, null);
  if (!pause) return null;
  if (pause.until && Date.parse(pause.until) <= now) {
    try {
      fs.unlinkSync(PAUSE);
    } catch {}
    return null;
  }
  return pause.until || "";
}

function pause(args) {
  const hours = typeof args.hours === "string" ? Number(args.hours) : NaN;
  const until = Number.isFinite(hours) && hours > 0 ? new Date(Date.now() + hours * 60 * 60 * 1000).toISOString() : null;
  writeJson(PAUSE, { at: new Date().toISOString(), until });
  console.log(`Syncing is paused on this machine${until ? ` until ${new Date(until).toLocaleString()}` : " until you run 'unpause'"}.`);
  console.log("Nothing is sent while paused. Work from this time is sent after you unpause, unless you make the session private.");
}

function unpause() {
  try {
    fs.unlinkSync(PAUSE);
  } catch {}
  console.log("Syncing is on again. Work done while paused goes out with the next sync.");
}

function preview(args) {
  const session = pickSession(args, process.cwd());
  console.log(`Preview for session ${session.id}. Nothing is sent.`);
  return sync({ "dry-run": true, session: session.id, days: "30" });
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
  let sessionId = namedSession(args);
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

function installHooks(remove = false, target = null) {
  const file = target ? target.file : claudeSettingsPath();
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
  const command = target ? target.command : (event) => `"${process.execPath}" "${path.join(HOME, "agent-standup.js")}" hook ${event}`;
  const timeout = target ? 60 : 10; // the agent gives a session-end hook at most 60 seconds
  for (const [name, event] of [["SessionStart", "session-start"], ["SessionEnd", "session-end"], ["Stop", "stop"]]) {
    const groups = withoutOurHooks(settings.hooks[name]);
    if (!remove) groups.push({ hooks: [{ type: "command", command: command(event), timeout }] });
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

// Connecting without a token: the server gives a short code, the developer approves it in the
// browser while signed in, and the token comes straight back here. It is never shown or typed.
async function startPairing(args) {
  const url = args.url.replace(/\/+$/, "");
  const response = await api({ url, token: "" }, "POST", "/api/v1/pairings", { machine: os.hostname().split(".")[0] }).catch(() => null);
  if (!response || !response.ok) throw new Error(`Could not reach ${url}${response ? ` (status ${response.status})` : ""}. Check the address.`);
  const pending = { url, code: response.data.code, secret: response.data.secret, plugin: Boolean(args.plugin), model: args.model, expires: Date.now() + response.data.expires_in * 1000 };
  writeJson(PAIRING, pending, 0o600);
  console.log(`Open this link in your browser and approve the code ${pending.code}:`);
  console.log(`  ${response.data.approve_url}`);
  return pending;
}

async function finishPairing(waitSeconds = 100) {
  const pending = readJson(PAIRING, null);
  if (!pending || pending.expires < Date.now()) {
    try {
      fs.unlinkSync(PAIRING);
    } catch {}
    throw new Error("There is no connection waiting for approval, or it expired. Start again with: connect --url <server>");
  }
  const deadline = Date.now() + waitSeconds * 1000;
  while (Date.now() < deadline) {
    const response = await api({ url: pending.url, token: "" }, "POST", "/api/v1/pairings/claim", { code: pending.code, secret: pending.secret }).catch(() => null);
    if (response && response.status === 200 && response.data.token) {
      fs.unlinkSync(PAIRING);
      return connect({ url: pending.url, token: response.data.token, plugin: pending.plugin, model: pending.model });
    }
    if (response && response.status !== 202) throw new Error(response.data.message || `The server answered ${response.status}. Start again with: connect --url <server>`);
    await new Promise((resolve) => setTimeout(resolve, 2000));
  }
  console.log(`Still waiting for approval of ${pending.code}. Approve it in the browser, then run: connect --finish`);
  process.exitCode = 2;
}

async function connect(args) {
  if (args.finish) return finishPairing();
  if (typeof args.url !== "string") throw new Error("Usage: connect --url <server> [--token <token>]");
  if (typeof args.token !== "string") {
    await startPairing(args);
    // In a terminal we can wait here. Run by an agent, the link has to be shown to the person first.
    if (process.stdout.isTTY && !args["no-wait"]) return finishPairing(300);
    console.log("After approving, run: connect --finish");
    return;
  }
  const config = { url: args.url.replace(/\/+$/, ""), token: args.token, model: typeof args.model === "string" ? args.model : "sonnet" };

  const me = await api(config, "GET", "/api/v1/me");
  if (!me.ok) throw new Error(me.status === 401 ? "The server rejected this token." : `Could not reach ${config.url} (status ${me.status}).`);

  // Installed as a plugin, the hooks and this script come with the plugin. Hooks an earlier
  // manual install left in the settings file are removed so nothing runs twice.
  if (args.plugin) {
    config.plugin = true;
    installHooks(true);
  } else if (__dirname !== HOME) {
    fs.mkdirSync(HOME, { recursive: true });
    fs.copyFileSync(SELF, path.join(HOME, "agent-standup.js"));
  }
  writeJson(CONFIG, config, 0o600);
  if (!args.plugin) installHooks();
  const mcp = registerMcp(config);

  console.log(`Connected as ${me.data.user.name}${me.data.user.squad ? ` (${me.data.user.squad})` : ""} to ${me.data.company || config.url}.`);
  console.log(`  Agent: ${me.data.agent.name}`);
  console.log(args.plugin ? "  Hooks: provided by the plugin" : `  Hooks: added to ${claudeSettingsPath()}`);
  console.log(mcp ? `  MCP:   "${MCP_NAME}" server registered` : `  MCP:   could not register automatically. Run: claude mcp add --transport http --scope user ${MCP_NAME} ${config.url}/mcp --header "Authorization: Bearer <token>"`);
  const repositories = me.data.repositories || [];
  console.log(repositories.length ? `  Synced repositories: ${repositories.join(", ")}` : "  No repositories are registered on the server yet, so nothing will sync. Ask an admin to add one.");
  console.log("\nYour work is summarised when a Claude Code session ends, and about every 30 minutes during a long one.");
  console.log(args.plugin ? "Preview what would be sent with /standup-preview." : `Preview what would be sent with:\n  node ${path.join(HOME, "agent-standup.js")} preview`);
}

// ---------------------------------------------------------------------------------------------
// Pull requests from CI. The pipeline sends the pull request (title, description, changed files
// and a redacted diff) and the server writes the stand-up entry, so nothing is installed per
// developer. Needs AGENT_STANDUP_URL and AGENT_STANDUP_REPO_TOKEN, and a full-depth checkout.

const MAX_DIFF_CHARS = 60000;

// What each CI system tells us about the pull request it is running for.
function pullRequestFromCi(env = process.env) {
  if (env.GITHUB_ACTIONS && env.GITHUB_EVENT_PATH) {
    const pr = (readJson(env.GITHUB_EVENT_PATH, {}) || {}).pull_request;
    if (!pr) return null;
    return {
      provider: "github", number: pr.number, url: pr.html_url, title: pr.title, description: pr.body || "",
      source_branch: pr.head && pr.head.ref, target_branch: pr.base && pr.base.ref,
      state: pr.merged ? "merged" : pr.state === "closed" ? "closed" : pr.draft ? "draft" : "open",
      author_login: pr.user && pr.user.login, base: pr.base && pr.base.sha, head: pr.head && pr.head.sha,
    };
  }
  if (env.GITLAB_CI && env.CI_MERGE_REQUEST_IID) {
    return {
      provider: "gitlab", number: env.CI_MERGE_REQUEST_IID, url: `${env.CI_MERGE_REQUEST_PROJECT_URL}/-/merge_requests/${env.CI_MERGE_REQUEST_IID}`,
      title: env.CI_MERGE_REQUEST_TITLE, description: env.CI_MERGE_REQUEST_DESCRIPTION || "",
      source_branch: env.CI_MERGE_REQUEST_SOURCE_BRANCH_NAME, target_branch: env.CI_MERGE_REQUEST_TARGET_BRANCH_NAME,
      state: env.CI_MERGE_REQUEST_DRAFT === "true" ? "draft" : "open",
      author_login: env.GITLAB_USER_LOGIN, author_email: env.GITLAB_USER_EMAIL, base: env.CI_MERGE_REQUEST_DIFF_BASE_SHA, head: env.CI_COMMIT_SHA,
    };
  }
  if (env.BITBUCKET_PR_ID) {
    return {
      provider: "bitbucket", number: env.BITBUCKET_PR_ID, url: `${env.BITBUCKET_GIT_HTTP_ORIGIN}/pull-requests/${env.BITBUCKET_PR_ID}`,
      title: "", description: "", source_branch: env.BITBUCKET_BRANCH, target_branch: env.BITBUCKET_PR_DESTINATION_BRANCH,
      state: "open", base: null, head: env.BITBUCKET_COMMIT,
    };
  }
  return null;
}

function completePullRequest(pr, cwd) {
  const head = pr.head && git(cwd, "cat-file", "-t", pr.head) ? pr.head : "HEAD";
  const base =
    (pr.base && git(cwd, "cat-file", "-t", pr.base) && pr.base) ||
    git(cwd, "merge-base", `origin/${pr.target_branch}`, head) ||
    git(cwd, "merge-base", pr.target_branch || "", head);
  if (!base) throw new Error(`Cannot find where this branch left ${pr.target_branch}. Check out the full history (fetch depth 0) in the CI job.`);

  const range = `${base}...${head}`;
  const lines = (text) => text.split("\n").map((line) => line.trim()).filter(Boolean);
  const commits = lines(git(cwd, "log", "--no-merges", "--format=%s", `${base}..${head}`)).slice(0, 30);
  return {
    provider: pr.provider, number: String(pr.number), url: pr.url, state: pr.state,
    title: pr.title || commits[commits.length - 1] || pr.source_branch,
    description: redact(String(pr.description || "")).slice(0, 6000),
    source_branch: pr.source_branch, target_branch: pr.target_branch,
    author_login: pr.author_login || undefined,
    // The person who wrote the commits, not the merge commit some CI systems check out.
    author_email: pr.author_email || lines(git(cwd, "log", "--no-merges", "--format=%ae", `${base}..${head}`))[0] || git(cwd, "log", "-1", "--format=%ae", head),
    commits,
    files: lines(git(cwd, "diff", "--name-only", range)).slice(0, 300),
    diff: redact(spawnSync("git", ["diff", "--no-color", "--unified=2", range], { cwd, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 }).stdout || "").slice(0, MAX_DIFF_CHARS),
  };
}

// Never fails the build unless asked to with --strict: a stand-up problem must not block a merge.
async function sendPullRequest(args) {
  const url = (typeof args.url === "string" ? args.url : process.env.AGENT_STANDUP_URL || "").replace(/\/+$/, "");
  const token = process.env[REPO_TOKEN_ENV];
  const fail = (message) => {
    console.log(`Agent Stand-Up: ${message}`);
    if (args.strict) process.exitCode = 1;
  };
  if (!url || !token) return fail(`set AGENT_STANDUP_URL and ${REPO_TOKEN_ENV} in the CI settings. Nothing was sent.`);

  const found = pullRequestFromCi();
  if (!found) return console.log("Agent Stand-Up: this job is not running for a pull request. Nothing to send.");
  let payload;
  try {
    // A finished pull request only changes the status of its entry: nothing to read from git.
    payload = found.state === "merged" || found.state === "closed" ? { provider: found.provider, number: String(found.number), state: found.state, url: found.url, title: found.title } : completePullRequest(found, process.cwd());
  } catch (error) {
    return fail(error.message);
  }
  if (args["no-diff"]) delete payload.diff;
  if (args["dry-run"]) return console.log(JSON.stringify({ ...payload, diff: payload.diff ? `${payload.diff.length} characters` : undefined }, null, 2));

  const response = await api({ url, token }, "POST", "/api/v1/pull_requests", payload, 90000).catch((error) => ({ ok: false, status: 0, data: { message: error.message } }));
  if (!response.ok) return fail(`the server answered ${response.status || "nothing"}: ${response.data.message || ""}`);
  if (response.data.removed !== undefined && !response.data.entry_url) return console.log("Agent Stand-Up: pull request closed without merging, its entry was removed.");

  const alerts = response.data.alerts || [];
  const how = response.data.summarized_by === "llm" ? "summarised by the LLM" : response.data.summarized_by ? "from the title and file names" : "marked as merged";
  const report = [`Agent Stand-Up: entry recorded (${how}): ${response.data.entry_url}`];
  if (!response.data.summarized_by) return console.log(report[0]);
  if (alerts.length === 0) report.push("No overlapping work found.");
  for (const alert of alerts) {
    report.push("", `[${alert.severity}] ${alert.title}`, `  ${alert.explanation || ""}`.trimEnd(), `  Next step: ${alert.recommendation || "compare notes before merging"}`, `  ${alert.url}`);
  }
  console.log(report.join("\n"));
  if (process.env.GITHUB_STEP_SUMMARY) {
    try {
      fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, `### Agent Stand-Up\n\n${alerts.length ? alerts.map((alert) => `- **[${alert.severity}] [${alert.title}](${alert.url})**: ${alert.recommendation || ""}`).join("\n") : "No overlapping work found."}\n`);
    } catch {}
  }
}

// ---------------------------------------------------------------------------------------------
// Slash commands. The same list becomes the plugin's skills and, in repo mode, the repository's.

const SKILLS = [
  { name: "standup-connect", plugin: true, hint: "<server url>", run: "connect --url $ARGUMENTS --plugin",
    description: "Connect this machine to the team's Agent Stand-Up server. Use when the user wants to set up, connect or reconnect Agent Stand-Up.",
    after: "Show the user the link and the code exactly as printed and ask them to approve it in their browser. When they say they have, run the second command below and report its result. If it says it is still waiting, ask again and re-run it.\n\n```\nnode {script} connect --finish\n```\n\nIf the user gave no server address, ask for it first (it is the address of their Agent Stand-Up web page)." },
  { name: "standup-status", run: "status --session ${CLAUDE_SESSION_ID}",
    description: "Show whether Agent Stand-Up is connected, whether syncing is on or paused, and whether this session will be synced. Use when the user asks about stand-up sync status." },
  { name: "standup-private", run: "private --session ${CLAUDE_SESSION_ID}",
    description: "Keep this session out of the team stand-up and delete anything it already sent. Use when the user says not to sync, record or share this session, wants it removed from the stand-up, or pasted something sensitive.",
    after: "Tell the user what was removed. If the output says a real secret may have been sent, repeat the advice to rotate it." },
  { name: "standup-resume", run: "resume --session ${CLAUDE_SESSION_ID}",
    description: "Let this session be synced to the team stand-up again after it was made private. Use when the user wants to undo making the session private.",
    after: "Make clear that the whole session will be synced, including the work done while it was private." },
  { name: "standup-pause", hint: "[hours]", run: "pause --hours $ARGUMENTS",
    description: "Pause all Agent Stand-Up syncing on this machine, optionally for a number of hours. Use when the user wants to stop syncing for a while.",
    after: "Leave out `--hours` when the user gave no number. Make clear that pausing only delays: work done while paused is sent after unpausing, and /standup-private is the way to keep a session out for good." },
  { name: "standup-unpause", run: "unpause",
    description: "Turn Agent Stand-Up syncing back on after a pause. Use when the user wants syncing to continue." },
  { name: "standup-preview", run: "preview --session ${CLAUDE_SESSION_ID}",
    description: "Show exactly what Agent Stand-Up would send to the team for this session, without sending anything. Use when the user wants to see or check what will be shared.",
    after: "Show the user the product summary, tech summary, files and topics from the output. This asks the model to write a summary, so it can take up to a minute." },
];

function skillFile(skill, script) {
  const lines = ["---", `name: ${skill.name}`, `description: ${skill.description}`];
  if (skill.hint) lines.push(`argument-hint: "${skill.hint}"`);
  lines.push("allowed-tools: Bash(node *)", "---", "", "Run this command and tell the user what it printed, in plain words:", "", "```", `node ${script} ${skill.run}`, "```");
  if (skill.after) lines.push("", skill.after.replaceAll("{script}", script));
  return lines.join("\n") + "\n";
}

// "plugin" skills run the copy of this script inside the installed plugin; repository skills run
// the copy committed to the repository.
function writeSkills(dir, mode) {
  const script = mode === "plugin" ? '"${CLAUDE_PLUGIN_ROOT}/client/agent-standup.js"' : `"$(git rev-parse --show-toplevel)/${REPO_DIR.split(path.sep).join("/")}/agent-standup.js"`;
  const written = [];
  for (const skill of SKILLS) {
    if (skill.plugin && mode !== "plugin") continue;
    const file = path.join(dir, skill.name, "SKILL.md");
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, skillFile(skill, script));
    written.push(skill.name);
  }
  return written;
}

// Writes everything repo mode needs into the repository, to be committed. The token is never
// written: it is read from the environment where the session runs.
function initRepo(args) {
  if (typeof args.url !== "string") throw new Error("Usage: agent-standup.js init-repo --url <server> [--dir <repository>] [--no-mcp]");
  const dir = typeof args.dir === "string" ? path.resolve(args.dir) : process.cwd();
  const root = git(dir, "rev-parse", "--show-toplevel");
  if (!root) throw new Error(`${dir} is not inside a git repository.`);
  const url = args.url.replace(/\/+$/, "");

  const target = path.join(root, REPO_DIR);
  fs.mkdirSync(target, { recursive: true });
  if (path.resolve(target, "agent-standup.js") !== SELF) fs.copyFileSync(SELF, path.join(target, "agent-standup.js"));
  writeJson(path.join(target, "config.json"), { url });

  const script = `"$CLAUDE_PROJECT_DIR/${REPO_DIR.split(path.sep).join("/")}/agent-standup.js"`;
  installHooks(false, { file: path.join(root, ".claude", "settings.json"), command: (event) => `node ${script} hook ${event} --repo` });

  const skills = writeSkills(path.join(root, ".claude", "skills"), "repo");

  if (!args["no-mcp"]) {
    const file = path.join(root, ".mcp.json");
    const mcp = readJson(file, {});
    mcp.mcpServers = mcp.mcpServers || {};
    mcp.mcpServers[`${MCP_NAME}-repo`] = {
      type: "http",
      url: `${url}/mcp`,
      headers: { Authorization: `Bearer \${${REPO_TOKEN_ENV}:-}`, "X-Agent-Standup-Email": `\${${EMAIL_ENV}:-}` },
    };
    writeJson(file, mcp);
  }

  console.log(`Repo mode set up in ${root}`);
  console.log(`  ${path.join(REPO_DIR, "agent-standup.js")}, ${path.join(REPO_DIR, "config.json")}, .claude/settings.json${args["no-mcp"] ? "" : ", .mcp.json"}`);
  console.log(`  Slash commands: ${skills.map((name) => `/${name}`).join(", ")}`);
  console.log("\nNext:");
  console.log("  1. Commit those files.");
  console.log(`  2. In the environment where sessions run, set ${REPO_TOKEN_ENV} to the repository token from the server (Admin > Repositories).`);
  console.log(`  3. Allow that environment to reach ${new URL(url).host}.`);
  console.log(`  4. People are recognised by their git email. Where git has no identity, set ${EMAIL_ENV}.`);
  console.log("\nThe hooks do nothing where the token is not set, and step aside on machines that ran 'connect'.");
}

async function status(args = {}) {
  const config = repoConfig || readJson(CONFIG, null);
  if (!config || !config.url || !config.token) {
    console.log("Not connected. Get the connect command from 'My agents' on your Agent Stand-Up server.");
    return;
  }
  const me = await api(config, "GET", "/api/v1/me").catch(() => null);
  if (!me) console.log(`Cannot reach ${config.url}.`);
  else if (!me.ok) console.log(`Server ${config.url} answered ${me.status}: ${me.data.message || "the token may be revoked"}.`);
  else {
    console.log(`Connected to ${config.url} as ${me.data.user.name} (${me.data.agent.name})${repoConfig ? ", through the repository token" : ""}.`);
    console.log(`Registered repositories: ${(me.data.repositories || []).join(", ") || "none"}`);
  }

  const until = pausedUntil();
  console.log(until === null ? "Syncing: on" : `Syncing: PAUSED${until ? ` until ${new Date(until).toLocaleString()}` : ""} (run 'unpause' to continue)`);
  const state = readJson(STATE, { synced: {} });
  console.log(`Last sync: ${state.lastSyncAt ? ago(Date.parse(state.lastSyncAt)) : "never"}`);

  const marks = readPrivate();
  let current = null;
  try {
    current = pickSession(args, process.cwd());
  } catch {}
  if (current) {
    const repo = repoFor(process.cwd());
    const registered = me && me.ok && repo ? (me.data.repositories || []).includes(repo.normalized) : null;
    const why = marks[current.id] ? "PRIVATE, not synced" : registered === false ? "not synced: this repository is not registered" : "will be synced";
    console.log(`This session (${current.id}): ${why}`);
  }
  for (const [id, mark] of Object.entries(marks)) {
    if (current && id === current.id) continue;
    console.log(`Private session: ${id}${mark.cwd ? ` (${mark.cwd})` : ""}${mark.server === true ? "" : " - server not told yet"}`);
  }
  console.log(`Log: ${LOG}`);
}

function disconnect() {
  const config = readJson(CONFIG, null);
  installHooks(true);
  if (config) registerMcp(config, true);
  for (const file of [CONFIG, STATE, LOCK, STOPS, PAUSE, PAIRING]) {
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
  // Without a personal connection, a repository set up for repo mode is used on its own.
  if (!args.repo && command !== "hook" && command !== "connect" && !readJson(CONFIG, null)) repoConfig = loadRepoConfig(process.cwd());
  if (args.repo && command !== "hook") {
    repoConfig = loadRepoConfig(process.cwd());
    if (!repoConfig) throw new Error(`Repo mode needs ${path.join(REPO_DIR, "config.json")} in the repository and ${REPO_TOKEN_ENV} in the environment.`);
  }
  switch (command) {
    case "connect":
      return connect(args);
    case "sync":
      return sync(args);
    case "pr":
      return sendPullRequest(args);
    case "init-repo":
      return initRepo(args);
    case "write-plugin-skills": // maintainers: regenerates skills/ after changing SKILLS
      return console.log(writeSkills(path.resolve(__dirname, "..", "skills"), "plugin").join("\n"));
    case "private":
      return makePrivate(args);
    case "resume":
      return resume(args);
    case "briefing":
      return console.log((await briefing(process.cwd())) || "Nothing to report.");
    case "status":
      return status(args);
    case "pause":
      return pause(args);
    case "unpause":
      return unpause();
    case "preview":
      return preview(args);
    case "disconnect":
      return disconnect();
    case "hook":
      return hook(args._[0], args).catch((error) => log(`hook ${args._[0]} failed: ${error.message}`));
    default:
      console.log("Usage: agent-standup.js <connect|status|preview|private|resume|pause|unpause|sync|init-repo|briefing|disconnect>  (see the top of this file)");
  }
}

if (require.main === module) {
  main().catch((error) => {
    log(`error: ${error.message}`);
    console.error(error.message);
    process.exitCode = 1;
  });
}

module.exports = { normalizeRemote, redact, localDate, relativeFiles, parseSummary, claudeCode, dueForStopSync, stopSyncMinutes, installHooks, markPrivate, isPrivate, readPrivate, noteSeen, sessionsIn, initRepo, loadRepoConfig, pausedUntil, pause, unpause, namedSession, writeSkills, SKILLS, pullRequestFromCi, completePullRequest };
