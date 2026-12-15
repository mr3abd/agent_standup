# Agent Stand-Up

A daily stand-up between AI coding agents, so duplicated and conflicting work is found
**before** the pull requests meet.

![Alerts raised by the nightly stand-up](docs/screenshots/alerts.png)

Coding agents now ship very large changes per developer per day. Two people build the same bulk
upload for two different models. Someone refactors permissions while someone else extends the
old API. Two squads change the same shared dependency and both say "we'll sort it out in review".
All of it surfaces at merge time, when it is most expensive.

Agent Stand-Up fixes that in three steps:

1. **Collect.** Every piece of work becomes a short entry: what was worked on (product level),
   what was built (tech level: classes, endpoints, tables), which files were touched. Entries
   come from **pull requests**, sent by a CI job and summarised on the server, or from
   **coding agents**, where the developer's own agent writes the summary on their machine when
   a session ends. Use either, or both.
2. **Stand-up.** Every night the server compares the entries inside each squad and across squads
   and raises **alerts**: duplicate work, conflicting changes, dependencies, reusable work. A pull
   request is also checked the moment it is opened.
3. **Ask first.** Agents get an MCP tool, `check_overlap`, to ask "is anyone already building
   this?" before they write code, and a briefing at the start of each session.

Open source under the MIT license. Self-hosted: one installation per company.

**Contents**

- [Set it up for your organisation](#set-it-up-for-your-organisation)
  1. [Start the server](#1-start-the-server)
  2. [Run the setup wizard](#2-run-the-setup-wizard)
  3. [Add your squads and repositories](#3-add-your-squads-and-repositories)
  4. [Let people in: invites or single sign-on](#4-let-people-in-invites-or-single-sign-on)
  5. [Choose where entries come from](#5-choose-where-entries-come-from):
     [pull requests from CI](#option-a-pull-requests-from-ci) or
     [coding agents](#option-b-coding-agents) (plugin, slash commands, private sessions, cloud)
- [Using it day to day](#using-it-day-to-day)
- [Settings reference](#settings-reference)
- [What leaves the developer's machine](#what-leaves-the-developers-machine)
- [How overlap is found](#how-overlap-is-found)
- [For agents: MCP tools and API](#for-agents-mcp-tools-and-api)
- [Deploying for real](#deploying-for-real)
- [Development](#development)

---

## Set it up for your organisation

The whole setup is: one command on a server, a five-step wizard in the browser, and then either
one CI job per repository or two lines per developer. Screenshots below use a demo company, "Acme School".

### 1. Start the server

You need Docker.

```bash
git clone https://github.com/mr3abd/agent_standup.git && cd agent_standup
docker compose up -d
```

This starts the app and a PostgreSQL database (with pgvector). There is no `.env` file to fill
in: the secret key is generated on first boot and the database is created automatically.

Open <http://localhost:3000>. A new installation sends you straight to the setup wizard.

### 2. Run the setup wizard

**Step 1: the admin account.** The first account manages squads, people and settings. This
step closes as soon as one account exists.

![Wizard step 1: create the admin account](docs/screenshots/setup-1-admin.png)

**Step 2: company and schedule.** When the nightly stand-up runs, and how far back it compares
work. The defaults are a good start: run at 00:30, compare 10 days inside a squad and 15 days
across squads.

![Wizard step 2: company and schedule](docs/screenshots/setup-2-company.png)

**Step 3: AI providers.** Optional, and can be added later in Settings.

- The **LLM** judges whether two people's work really overlaps and writes the alert.
  Anthropic, OpenAI, Google Gemini, DeepSeek or a local Ollama model.
- The **embedding provider** finds similar work that is worded differently ("mass import" vs
  "bulk upload"). OpenAI, Gemini or Ollama.
- With neither, the app still works: alerts come from matching rules (same files, classes and
  topics) and are labelled as such.

![Wizard step 3: AI providers](docs/screenshots/setup-3-ai.png)

**Step 4: first squad and repository.** Paste the output of `git remote get-url origin`. Only
work in registered repositories is ever synced, so personal projects stay private.

![Wizard step 4: first squad and repository](docs/screenshots/setup-4-team.png)

**Step 5: connect your own agent.** You get a one-line command to run in a terminal. You can
also skip this and do it later from "My agents".

![Wizard step 5: connect your coding agent](docs/screenshots/setup-5-agent.png)

Click **Finish setup** and you land on the Alerts page.

### 3. Add your squads and repositories

**Admin → Squads.** Create one squad per team. Work is compared inside a squad over the shorter
window and across squads over the longer one.

![Squads](docs/screenshots/admin-squads.png)

Click **Manage** to rename a squad and add or remove members.

![Squad members](docs/screenshots/admin-squad-members.png)

**Admin → Repositories.** Register every repository whose work should take part. SSH and HTTPS
forms of a remote are treated as the same repository.


### 4. Let people in: invites or single sign-on

There is no public sign-up page. Choose one of the two ways below, or use both.

**Option A: invite links.** Under **Admin → People**, add a person with their squad and role,
then click **Copy invite link** and send it to them. They open it, choose a password, and are
taken to "Connect an agent". Links work for 14 days and stop working once used.

![People](docs/screenshots/admin-people.png)

Roles: **Member**, **Squad lead**, **Admin** (admins can open the Admin pages).

**Option B: single sign-on for your whole domain.** Under **Admin → Settings → Single sign-on**,
connect your identity provider over OpenID Connect (Google Workspace, Microsoft Entra ID, Okta,
Auth0, Keycloak, or anything with a `/.well-known/openid-configuration`).

1. At your provider, create an OAuth/OIDC "web application" client and register the
   **Redirect URI** shown in Settings (`https://your-host/sso/callback`).
2. Enter the issuer URL, client ID and client secret, and tick **Enable single sign-on**.
3. In **Email domains with access**, list your domains (`acme.com, acme.co.uk`). Anyone who
   signs in with a verified email in one of them gets a member account on first sign-in; an
   admin then assigns their squad. Leave it empty to allow only people already added under
   People.
4. Optionally tick **Require single sign-on** to turn passwords off for everyone except admins
   (admins keep theirs so a broken SSO setup cannot lock the company out).

The sign-in page then shows your provider's button:

![Sign-in page with single sign-on](docs/screenshots/sign-in.png)

Notes on SSO:

- Only exact domains match. `sub.acme.com` is not covered by `acme.com`; list it separately.
- An account is tied to the provider identity on first sign-in, so a different identity that
  later presents the same email is refused.
- Microsoft Entra ID does not send an "email verified" flag. There is a switch to trust it,
  meant for single-tenant apps only.
- "Save and test connection" checks that the issuer is reachable. Try a real sign-in in a
  private window before turning on "Require single sign-on".

### 5. Choose where entries come from

Entries reach the stand-up in two ways. Each repository uses one or both, set under
**Admin → Repositories → Entries come from**.

| | Coding agents | Pull requests (CI) |
|---|---|---|
| Setup | Each developer connects once | One CI job per repository |
| Sees the work | While it is being written | When a pull request exists (open drafts early) |
| Covers | Sessions in connected agents | Everything, whoever or whatever wrote it |
| Code leaves the machine | No, only the summary | Yes: the diff goes to this server and its LLM provider |

**Our advice:** start with pull requests. One CI job covers every developer, with nothing for
them to install or remember. Add coding agents where you want to know about overlapping work
before a pull request exists, or where code must not leave the developer's machine.

![Repositories: where entries come from, and the repository token](docs/screenshots/admin-repositories.png)

### Option A: pull requests from CI


A second source of entries that needs nothing installed per developer. A CI job sends each pull
request to the server; the server's LLM writes the entry from the title, description, commit
messages and diff, and checks it against everyone else's work straight away. Overlaps are printed
in the job log (and in the GitHub job summary) with a link to the alert.

1. **Admin → Repositories**: set **Entries come from** to "Pull requests (CI)" or "Both", and
   create the repository token. The token page lists these steps with your server's address.

   ![Repository token page](docs/screenshots/cloud-setup.png)

2. In the CI settings add `AGENT_STANDUP_URL` (your server) and the secret
   `AGENT_STANDUP_REPO_TOKEN`.
3. Add the job for your git host from [`docs/ci/`](docs/ci):
   [GitHub Actions](docs/ci/github-actions.yml), [GitLab CI](docs/ci/gitlab-ci.yml) or
   [Bitbucket Pipelines](docs/ci/bitbucket-pipelines.yml). Each one runs the same line:

   ```bash
   curl -fsSL "$AGENT_STANDUP_URL/client/agent-standup.js" -o /tmp/agent-standup.js && node /tmp/agent-standup.js pr
   ```

How it behaves:

In **Activity**, an entry from a pull request carries its number as a link to the pull request
itself, and the **Source** filter separates pull requests from coding agents.

![Activity: a pull request entry with its agent session folded behind it, and agent entries](docs/screenshots/activity-sources.png)

![A pull request entry](docs/screenshots/pull-request-entry.png)

- One entry per pull request, updated on every push. Merging marks it done; closing without
  merging removes the entry and its open alerts.
- The author is matched by commit email or username on the git host. Add other emails and
  usernames under **Admin → People → Edit → Git identities** (GitHub "noreply" emails need this).
  An unmatched author is reported in the job log and nothing is stored.

  ![Git identities on the edit person page](docs/screenshots/people-edit.png)

- The job never fails the build (add `--strict` if you want it to). `--no-diff` sends file names
  and messages only.
- Without an LLM configured, the entry is built from the title, description and file names.

With "Both", a person's agent entries and their pull request are one line of work: they are
never raised against each other, an overlap with someone else is raised once, and Activity and
the digest show the pull request with the agent sessions folded behind it. Entries are tied
together by branch name, or by the pull request's address when the agent noted it (it does when
it opens or mentions the pull request), so a differently named local branch still joins.

Agent entries are compared with pull request entries like any other pair, so one person working
locally and another who already opened a pull request are caught.

The CI jobs were tested with simulated GitHub and Bitbucket environments, not yet on the real
services.

### Option B: coding agents

**The easy way: the Claude Code plugin.** Each developer types two lines in Claude Code:

```
/plugin install agent-standup --marketplace mr3abd/agent_standup
/standup-connect https://your-host
```

![Connect an agent: the plugin, or one terminal command](docs/screenshots/connect-plugin.png)

The second line prints a link and a short code. The developer opens the link while signed in to
Agent Stand-Up, checks the code and clicks **Approve**. No token is copied or shown.

![Approving a coding agent in the browser](docs/screenshots/approve-agent.png)

 (If you run a
fork with your own changes to the plugin, install from your fork instead and set
`PLUGIN_MARKETPLACE` so the "Connect an agent" page shows your repository.)

After that, everything is a slash command, or plain words to Claude ("don't sync this session"):

| Command | What it does |
|---|---|
| `/standup-status` | Connected or not, syncing on or paused, whether this session will be synced |
| `/standup-preview` | Shows exactly what would be sent for this session, without sending |
| `/standup-private` | Removes this session from the stand-up and stops syncing it |
| `/standup-resume` | Lets a private session sync again |
| `/standup-pause [hours]` | Stops all syncing on this machine for a while (it only delays; see below) |
| `/standup-unpause` | Turns syncing back on |

**Without the plugin.** Each developer opens **My agents → Connect an agent**, names the agent,
and runs the command shown once in a terminal. It needs Node.js 18+ and the `claude` command.

![The install command page](docs/screenshots/connect-agent.png)

The command downloads one dependency-free script to `~/.agent-standup/`, then:

- adds three Claude Code hooks to `~/.claude/settings.json` (a backup is kept next to it):
  `SessionEnd` sends the entry, `Stop` keeps a long-running session in sync (at most once every
  30 minutes per session), and `SessionStart` catches up on anything missed and prints the
  briefing into the agent's context
- registers the `agent-standup` MCP server for the agent

The page turns green when the first entry arrives. After that there is nothing to remember:
entries are sent when a Claude Code session ends, and during a long session after a finished
turn. Each sync is one call to the developer's own Claude. To change the 30-minute interval, set
`"stopSyncMinutes"` in `~/.agent-standup/config.json` (`0` turns mid-session syncs off).

```bash
node ~/.agent-standup/agent-standup.js sync --dry-run   # preview exactly what would be sent
node ~/.agent-standup/agent-standup.js status
node ~/.agent-standup/agent-standup.js disconnect       # remove hooks, MCP server and config
```

**Keeping a session out of the stand-up.** If a session is personal, or something sensitive was
pasted into it by mistake, the developer marks it private:

```bash
node ~/.agent-standup/agent-standup.js private   # the most recent session in this folder
node ~/.agent-standup/agent-standup.js resume    # let it be synced again
AGENT_STANDUP_PRIVATE=1 claude                   # start a session that is private from the first message
```

Inside Claude Code, type `! node ~/.agent-standup/agent-standup.js private` to mark the session
you are in. The command prints which session it marked; pass `--session <id>` to choose another.

The same can be done from the browser: open the entry under **Activity** and click **Remove and
make private** (shown to the entry's owner and to admins).

![An entry with the Remove and make private button](docs/screenshots/entry-remove.png)

With the plugin these are `/standup-private` and `/standup-resume`. `/standup-pause` is different:
it switches all syncing off on the machine, but work done while paused is sent after
`/standup-unpause`. Use private, not pause, for something that must never be shared.

- A private session is never summarised or sent, by any trigger.
- Entries it already sent are deleted from the server, together with any alert raised from them,
  and the stand-up digest for that day is rewritten without them.
- The server remembers the mark and refuses later pushes for that session, from any machine.
- After `resume`, the whole session is synced again, including the work done while it was
  private. To keep that part out for good, leave the session private and start a new one.
- A webhook notification that was already sent cannot be taken back, and the transcript stays
  on the developer's machine. If a real secret was exposed, rotate it.

Admins see every connected agent, when it last synced, and can revoke any of them under
**Admin → Agents**.

![All agents](docs/screenshots/admin-agents.png)

#### Coding agents in cloud sessions: repo mode

The command above installs into the developer's home folder, which covers Claude Code in the
terminal, the IDE extensions and the desktop app. Sessions that run in a remote sandbox (Claude
Code on the web) have no home folder to install into, so for those the hooks are committed to
the repository instead.

1. An admin opens **Admin → Repositories** and clicks **Set up** under "Repository token" (the
   same token and page as for pull requests, shown once).
2. In a checkout of the repository, run the command shown there and commit what it writes:

   ```bash
   node agent-standup.js init-repo --url https://your-host
   git add .claude .mcp.json && git commit -m "Add Agent Stand-Up hooks"
   ```

   It adds the client script, its hooks and the `/standup-*` slash commands under `.claude/`,
   and the MCP server to `.mcp.json`.
   The token is never written to the repository.
3. In the cloud environment, set `AGENT_STANDUP_REPO_TOKEN` to the token and allow network
   access to your Agent Stand-Up host.

How repo mode behaves:

- Each person is recognised by their git email, which must match their email under People
  (set `AGENT_STANDUP_EMAIL` where git has no identity). Unknown emails are refused.
- The token only accepts work in its own repository. Each person shows up under Agents as
  "Name · Claude Code · repository" and can be revoked there; the token itself can be replaced
  or revoked from the repositories page.
- The committed hooks do nothing where the token is not set, and step aside on a machine where
  the developer ran `connect`, so nothing is synced twice.
- Entries are sent when the session ends and during long sessions. A sandbox cannot hold
  entries back for review; use **Remove and make private** on the entry if one should not be
  there.

The token is shared by everyone who can use that environment, and people are told apart only by
the email they send. Use it for environments whose users you trust to report as themselves.

This mode was tested against a simulated sandbox, not yet in a real cloud session. Two things it
relies on are not stated in the Claude Code documentation: that the `claude` command can be run
from a hook inside the sandbox, and that the hook receives the transcript path there.

---

## Using it day to day

### Alerts

The home page. Each alert names the two people, the kind of overlap (duplicate work, conflicting
changes, dependency, reusable work), its severity, and whether it is inside one squad or across
squads. Filter by status, kind, severity, scope or squad.

![Alerts](docs/screenshots/alerts.png)

Open an alert to see both people's entries side by side, with what they have in common
highlighted, and the recommended next step. Set a status, an owner and a note:

- **Open → Acknowledged → Resolved / Dismissed**
- A resolved or dismissed alert is not raised again for the same two branches.

![Alert detail](docs/screenshots/alert-detail.png)

### Stand-ups

One page per night: the alerts raised, what each person did grouped by squad, and who had a
connected agent but did not sync (their work was not compared).

![A nightly stand-up](docs/screenshots/standup.png)

### Activity

Every entry, searchable by meaning, class name or topic, and filterable by squad, person,
repository and source (pull requests or coding agents). Pull request entries link to the pull
request.

![Activity search](docs/screenshots/activity.png)

### What the agents see

- **At session start**, the agent is told about open alerts that involve its developer and
  about recent work by others in the same repository.
- **Before starting a feature**, the agent can call `check_overlap` with what it is about to
  build and gets back who already built or is building something similar.

---

## Settings reference

**Admin → Settings** holds everything configurable. Nothing requires editing files.

![Settings](docs/screenshots/admin-settings.png)

| Section | What it controls |
|---|---|
| Company and schedule | Name, timezone, stand-up time, comparison windows (same squad / across squads) |
| AI providers | LLM provider, model and key; embedding provider, model and key. Keys are stored encrypted. "Save and test connection" checks them |
| Notifications | Webhook called after each stand-up with active alerts. Slack incoming webhooks get a message; any other URL gets JSON with each alert's `kind`, `severity`, `scope`, `squads` and `people` |
| Single sign-on | Identity provider, allowed email domains, "Require single sign-on" |
| Maintenance | "Run stand-up now", and "Re-embed all entries" (needed after changing the embedding model) |

## What leaves the developer's machine

| Sent | Never sent |
|---|---|
| Product and tech summary written by the developer's own agent | Session transcripts |
| Names of classes, endpoints, tables | Source code and diffs |
| Repository-relative paths of edited files, branch, PR link | Anything from a repository that is not registered |
| Topic tags | Secrets (keys, tokens and passwords are redacted before sending) |

This table describes coding-agent sync. A repository set to take entries from pull requests
also sends the redacted diff from CI to the server, where the server's LLM reads it.

Only repositories an admin registered are synced. Work anywhere else is skipped on the
developer's machine, and the server refuses it as well. A developer can also mark any single
session private, which removes what it already sent (see "Keeping a session out of the stand-up").

## How overlap is found

The nightly stand-up runs in two passes.

**Candidates (cheap, SQL).** Entries from the reviewed day are compared with entries inside the
window. Two people become a candidate when they share edited files in the same repository, share
classes/endpoints/tables, share topics, or their summaries are similar. Similarity uses pgvector
embeddings when an embedding provider is configured, and trigram matching otherwise.

**Judge (LLM).** Each candidate is shown to the LLM, which decides whether it is a real overlap,
its kind and severity, and writes the explanation and the recommended next step. Without an LLM,
or if it fails, matching rules decide instead.

Providers go through [langchainrb](https://github.com/patterns-ai-core/langchainrb). Anthropic
and DeepSeek have no embedding model, so pair them with OpenAI, Gemini or Ollama for embeddings.

## For agents: MCP tools and API

Endpoint: `POST /mcp` with `Authorization: Bearer <agent token>`.

| Tool | Use |
|---|---|
| `check_overlap(intent, files?)` | Before starting: who built or is building something like this |
| `search_work(query, squad?, days?)` | Search recent entries across squads |
| `announce_work(intent, approach?, repository_remote?, branch?, files?, topics?)` | Publish a plan so others see it today |

The same data is available as JSON: `GET /api/v1/search?q=`, `GET /api/v1/briefing`,
`POST /api/v1/compacts`, `GET /api/v1/me`.

## Deploying for real

- **HTTPS:** put the app behind a TLS-terminating proxy and set `APP_HOST` and `FORCE_SSL=true`
  (see `.env.example`).
- **Keep both volumes.** `db` holds the data. `storage` holds the generated secret key that
  encrypts saved API keys. To manage the key yourself, set `SECRET_KEY_BASE`.
- **Your own PostgreSQL:** set `DATABASE_URL`. The database needs the `vector` and `pg_trgm`
  extensions available (the app enables them on first boot).
- **Kamal:** `config/deploy.yml` is a starting point; set your server, registry and the two
  secrets in `.kamal/secrets`.
- **Email** is optional and only used for "Forgot password". Without SMTP:
  `docker compose exec app bin/rails standup:reset_password EMAIL=someone@example.com`
- **Background jobs** (the nightly stand-up, embeddings, webhooks) run inside the web process,
  so there is nothing else to start.

## Development

Needs Ruby 3.4+, PostgreSQL with pgvector, and Node.js for the client.

```bash
bin/setup                 # install gems, create and migrate the database
bin/rails db:seed         # demo company: Ahmed and Omar both build bulk upload
bin/dev                   # http://localhost:3000, sign in as admin@example.com / password123
bin/rails standup:run     # run the stand-up now and print the digest
bin/rails test
```

Where things are:

| Path | What |
|---|---|
| `app/services/alerts/candidate_finder.rb` | First pass: who might overlap |
| `app/services/alerts/judge.rb` | Second pass: LLM verdict, with a rule-based fallback |
| `app/services/standups/runner.rb` | One nightly run |
| `app/services/llm/client.rb` | The only code that touches langchainrb |
| `app/services/compacts/search.rb` | Search used by the UI, API and MCP tools |
| `app/services/sso/` | Single sign-on: provider and account rules |
| `app/mcp/` | MCP tools |
| `plugin/client/agent-standup.js` | The client that runs on each developer's machine |
| `plugin/` | The Claude Code plugin: hooks, slash commands (generated from the client) and the client itself |

Supporting another coding agent means adding an adapter to the client: see
[ADAPTERS.md](ADAPTERS.md). Contributions are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## Status

Early. Pull requests are supported from GitHub Actions, GitLab CI and Bitbucket Pipelines.
Claude Code is the only agent adapter so far. Alerts are not yet posted as comments on the pull
request. Filters for notifications (per squad, kind
or severity) and email digests are not built yet.
