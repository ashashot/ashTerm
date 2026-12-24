# Decisions

Architectural and product decisions for ashTerm: what was decided, why, and which alternatives were considered.

## 2026-12-14 — Cross-project rooms: leads see and reach other rooms

**Decision.** A room lead must be able to see the rooms of other projects and their leads, and write to them. Discovery is scan-based, not registry-based.

**Why.** Rooms live in each project's `.ashterm/room.json`; the source of truth stays there. A central registry would duplicate state that projects already own and could go stale when a project is moved, deleted, or edited by hand. The app already scans project folders (`ProjectScanner`), so discovery reuses a mechanism that exists and is tested.

**Contract.**

- `RoomDirectory` (AshCore, `Projects/`): scans a root (default the projects root the app already uses) for folders containing `.ashterm/room.json` and returns one entry per room: project path, project name, room name, lead (name, role, paused), agent count. Results are cached for a short TTL (30 s) because `ashterm rooms` may be called often.
- `ashterm rooms`: lists every known room with its project and lead; the caller's own room is marked. Works for any agent, shows nothing private beyond names and roles.
- `ashterm msg <project>/<agent> "<text>"`: a lead writes to a lead of another room. Allowed only when the caller is a lead and the recipient is a lead of a different project. Delivery goes to the recipient project's inbox and chat, with the sender shown as `<project>:<agent>` so the origin stays visible.
- Addressing: `<project>` is the folder name; when several projects share a name the command lists the candidates instead of guessing.
- `ashterm team` keeps working as before; it gains a line pointing to `ashterm rooms` for leads.

**Alternatives considered.**

1. *Central registry file* (`~/Library/Application Support/ashTerm/rooms.json`, updated on every roster change): faster lookups, but a second source of truth that must be reconciled with moved/deleted projects and hand-edited rosters. Rejected.
2. *Peer-to-peer only within one project* (current state): leads already see other rooms of the same project, but nothing crosses project boundaries. Rejected because the user's workflow spans projects.
3. *Networked discovery (Bonjour/mDNS)*: out of scope — rooms on one Mac are folders on one disk; scanning is enough.

**Rules unchanged.** Inside a room everyone writes to everyone; across rooms only lead to lead. The new command must not weaken this: a non-lead calling `ashterm msg <project>/<agent>` is refused with the same message as today.

## 2026-12-14 — Fallback to a local model when limits run out

**Decision.** When an agent runs on a paid or cloud model and its limits run out, ashTerm switches it to a local model automatically, resuming the conversation, and tells the user what happened.

**Why.** The user's agents should keep working when a subscription window closes or API tokens run out, without the user restarting anything by hand. A local server (Ollama, LM Studio) is already a first-class preset family (`claude-local`, `codex-local`), so the machinery exists.

**Contract.**

- Trigger: `UsageLimits` reports a reached limit (5-hour or 7-day window), or the agent reports a quota error. The existing status-line parsing is the source of truth; no new collector.
- Action: relaunch the agent with its local preset, carrying the conversation (`relaunch(_:project:resume:)` already resumes Claude conversations by ID). The agent announces the switch in its session; a macOS notification goes to the user.
- Setting: per project, "Fall back to a local model", on by default — the user asked for automatic behaviour — with a prominent off switch on the project dashboard.
- Limits of the promise: a local model is not a drop-in replacement; the switch is announced, never silent, and the user can switch back with one click.
- Implementation: `SessionStore.checkFallbacks` every 5 s; only an agent that is not mid-turn is switched. The agent's original preset and model are kept in `RoomAgent.fallback` (`Roster.fallBack` / `switchBack`), shown in the "Subscription Limits" card with *Switch Back*. Codex falls back to `codex-local`, everything else to `claude-local`. With no local model chosen, the user is told once instead. An agent the user switched back is left alone for an hour, so a window that has not reset does not bounce it straight back.

**Alternatives considered.**

1. *Notify only, switch by hand*: rejected — the user asked for automatic switching.
2. *Switch silently*: rejected — a model change mid-task must stay visible; silent switches erode trust.
3. *Switch for API-billed agents on "tokens running out"*: there is no local quota signal for API billing, so the trigger is the subscription limit and explicit quota errors only.

## 2026-12-14 — Pending approvals on the project dashboard

**Decision.** The project dashboard shows every agent of every room that is waiting for the user, with quick approve / reject / open actions.

**Why.** With several rooms of agents, the user loses track of which agent is waiting for an answer; finding it means opening sessions one by one. The activity states already exist (`AgentActivity`, `guessedActivity`); only the aggregation is new.

**Contract.**

- Source: sessions of the project whose agent activity is `waitingForInput` or `needsAttention` (the same states the sidebar and notifications use). No new process scanning.
- Dashboard section "Waiting for you": one row per waiting agent — role, room, project, how long it waits, the last line of its question.
- Actions: *Open* selects the session; *Approve* and *Reject* press the keys of the agent's own permission menu (Enter or `y` for Codex to allow once, Escape to decline), without Return. They appear only while a menu is recognised on the screen (`ApprovalPrompt`: a question line with a numbered or Yes choice under it); an attention without a menu offers *Open* only, so nothing is typed blindly.
- A bell at the agent's own prompt (Claude reports `idle`) means a finished turn, not a question, and is not listed.
- Scope: the rooms of one project. A global cross-project "waiting" view is a possible later step, not part of this decision.

**Alternatives considered.**

1. *Rely on notifications alone*: rejected — notifications are transient and the user asked for a place to act.
2. *A separate approvals queue with its own storage*: rejected — the waiting state is derivable from live sessions; storing it would duplicate truth and go stale.

## 2026-12-14 — Open-source packaging

**Decision.** The project goes open source under the MIT license, repository name `ashTerm`, public.

**Why.** The goal is a terminal people adopt and talk about; MIT is the lowest-friction license for adopters and the default for developer tools. A public repository is the distribution channel.

**What follows from it.**

- `LICENSE` (MIT), `README.md` with a demo GIF and screenshots, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`.
- GitHub Actions CI: build and tests on every push and pull request (macOS runner).
- Issue and pull-request templates.
- `UserInterfaceState.xcuserstate` must leave the git index before the first public commit; it is local editor state.
- Releases: notarized DMG through GitHub Releases; auto-update (Sparkle) is a later step, not a blocker for the first public release.

**Alternatives considered.** Apache-2.0 (patent grant, more text, slower to read) and GPL (keeps derivatives open, scares off some adopters). MIT chosen for reach; a patent grant can be added later without breaking anyone.

## 2026-12-14 — Restart: clean sidebar and bulk agent relaunch

**Decision.**

1. ashTerm no longer reopens the sessions that were open when it quit. The `RestorableSession` save/restore path, the `restoreSessions` preference and the "Restore sessions after restart" toggle are removed. On relaunch the sidebar starts with a single new session and no leftovers of the previous run; this overrides the restore bullet of SPEC §3.1.
2. Room agents get a bulk relaunch: `SessionStore.relaunchAll(in project: String, room: Room? = nil)` starts every closed, unpaused agent of the project (or of one room), each on its own preset and model. The project dashboard gets a "Launch all agents" button for the whole project and, on each room card, the same button for one room — the room card on the dashboard is the room's UI, the room sheet has no room-level view; the project context menu in the sidebar offers the project-level action too. Relaunching a single agent stays as it is (click on a closed agent, or its context menu).
3. A relaunch — single or bulk — starts the agent on the model it was stopped on. For local-model presets the per-agent model (`RoomAgent.model`) wins over the global local model for that one command; when the agent has none recorded, the global one is used.

**Why.** After a restart the user saw half-dead sessions in the sidebar — shells whose agents died with the previous run — and every room agent marked closed, revivable only one click at a time. The restore feature promised a continuity it could not keep: the agent process is gone with the app, so a restored shell is a stranger to the roster that still names it. The user asked for the dead entries to be gone from the sidebar and for one-click revival of the team instead. Bulk relaunch keeps the roster's promise — name, mailbox, room and model survive the restart — while the sidebar stays honest about what actually runs.

**Contract.**

- `relaunchAll(in:room:)` returns a summary: launched agent names, skipped because paused, skipped because already running, failed with a reason. Paused and live agents are never touched; one failure does not abort the rest.
- The summary reaches the user as a notice line in the dashboard header, under the error line: both buttons live on that dashboard, so one line covers them; it is a notice, not an error dialog, and `roomError` keeps its current meaning of a single operation's failure.
- `AgentPreset.command(prompt:model:…)` honours a non-empty `model` for local presets too (`--model <name>` after the environment prefix); `relaunch` passes `agent.model` for every preset, local included. The "choose a local model" gate in `relaunchProblem` fires only when the agent's own model is empty and the global local model is empty as well — an agent with a recorded model is never blocked by an empty global one.
- `terminateAll` no longer writes `RestorableSession`; a stale `restorableSessions` key in UserDefaults is removed at launch.
- History is untouched: closed sessions and their output stay in the history, and a past session can still be reopened from there by hand.
- UI strings stay English: "Launch all agents" on the dashboard and in the room sheet; the per-agent "Start New Session" / "Resume Conversation" menu stays.

**Alternatives considered.**

1. *Full restore — relaunch every agent together with its session at startup*: continuity without a click, but it spends the user's quota without asking and fights the pause button and the approvals queue; rejected — the user asked for the dead entries to be gone, and the bulk buttons cover the need.
2. *Keep restore but collapse closed agents in the sidebar*: hides the roster instead of fixing it; the room would vanish from the sidebar until revived, and the dead sessions would still be there.
3. *Per-agent relaunch only, no bulk*: what exists today; the user called it inconvenient for a whole team after a restart.

## 2026-12-15 — Phone remote, stage 1: local network

**Decision.** ashTerm serves a phone app and a JSON API itself, on the local network, off by default (Settings → Remote). The phone app is a web app (PWA) the Mac serves; added to the home screen it opens full screen like a native app.

**Why.** The user wants to follow and steer agents from the phone: read and write project chats, answer approvals, look at sessions. A page served by the app works on any phone today, needs no App Store, no build of a second app and no account; the API it uses is the same one a native iOS app would use later.

**Contract.**

- `HTTPServer` (AshCore, `Remote/`): Network.framework listener on every interface, default port 47321, Bonjour `_ashterm._tcp`; one request per connection, bodies up to 1 MB.
- Pairing: a 256-bit token, made once and kept in preferences. The QR code in Settings encodes `http://<mac>.local:<port>/#token=…`; the fragment never reaches a server or a log, the page moves it to its storage. Every `/api/*` call sends `Authorization: Bearer`. Ten wrong tokens from one address lock it out for ten minutes. *Unpair All Phones* makes a new token.
- API: `GET /api/state` (projects with rooms and agents, approvals, sessions), `GET|POST /api/chat`, `POST /api/approval`, `GET /api/session` (screen text), `POST /api/session/input`.
- Typing into sessions is a separate switch, off by default: it gives the phone the power of the keyboard. Without it the phone chats and answers approvals only.
- The phone polls (2.5 s, 1 s on a session screen). Polling works the same through any tunnel or VPN, which matters for stage 2.

**Stage 2: from the internet.** Not built yet. The simplest safe path is a VPN such as Tailscale: the Mac's 100.x address already appears in the pairing list and traffic is encrypted end to end, with no port opened to the internet. A relay of our own (Mac connects out, phone connects to the relay, end-to-end encryption with a key from the QR code) is the alternative if a VPN is too much for users.

**Alternatives considered.**

1. *Native iOS app first*: better notifications and feel, but a second app to build, sign and install before anything works. Kept for later on the same API.
2. *HTTPS with a self-signed certificate*: phones warn on every visit and refuse to install such a page as an app. Plain HTTP with a token is accepted for a trusted LAN; outside the LAN, a VPN carries the encryption.
3. *Server-sent events or WebSockets*: fewer requests, but more code on both ends and fragile through proxies; polling is enough at this scale.

## 2026-12-21 — Project state stays in files, not a database

**Decision.** A project's state — `.ashterm/room.json`, `tasks.json`, `chat.jsonl`, `inbox` — stays as plain files inside the project folder. It is not migrated to a database. The SQLite store remains for app-internal session history only.

**Why.** These files are the contract between ashTerm and the agents: the `ashterm` CLI and every agent process read and write them, so a format change would break all agents at once. They travel with the project — moving, copying or deleting a folder moves its state with it, which a database cannot do. They are human-readable and can be hand-edited. A database would become a second source of truth that must be reconciled whenever a project is moved, deleted, or edited by hand — the same objection that ruled out a central room registry (2026-12-14). The real performance bottlenecks are elsewhere (process polling, git subprocesses, unindexed history queries) and are being addressed without changing storage.

**Alternatives considered.**

1. *Migrate `.ashterm/` state to SQLite*: faster lookups, but it breaks the agent contract, decouples state from the project folder, and creates a second source of truth to reconcile. Rejected.
2. *Hybrid — files for agents, database for app reads*: keeps the contract but adds a sync layer and a second source of truth. Rejected — the files are small and the app already reads them directly.

**Scope.** Project state only. The session history store (commands, agents, processes, events) is app-internal, does not travel with the project, and stays in SQLite; its slow queries get indexes and bounded windows instead.

## 2026-12-21 — Control-socket identity is a coordination label, not an auth boundary

**Decision.** The control socket (`~/Library/Application Support/ashTerm/control.sock`) identifies its caller by `ASHTERM_SID` only. This is accepted as is: the `sessionID` is a coordination label, not a secret. The socket's security boundary is the user account (`chmod 0600`), not per-agent credentials.

**Why.** ashTerm is a single-user Mac app and its agents run as that user. The socket is `chmod 0600`, so only that user can connect — that is the real boundary. Any process running as the user can already read and write `.ashterm/` (roster, mailbox, tasks) directly, so connecting to the socket and setting any `ASHTERM_SID` grants no ability the same-user file access does not already grant. The handler's lead check (`roster.isLead(caller)`) coordinates room rules but does not defend against a same-user process, which could edit `room.json` itself. Per-agent secrets would not change this — a same-user process could read them too.

**Alternatives considered.**

1. *Per-agent secrets verified on the socket*: rejected — the secrets would live in files or environment the same user can read, so they add no real boundary.
2. *Kernel peer credentials (UID)*: the user-level boundary is already `chmod 0600`; peer credentials cannot tell one agent process from another (all run as the same user), so they do not help.
3. *Accept as inherent*: chosen — consistent with the single-user threat model and the file-based contract (2026-12-21).

**Scope.** Control socket only; the phone remote (HTTP) has its own token boundary (2026-12-15). Revisit if ashTerm ever runs agents under different users or the threat model widens past one trusted user.

## 2026-12-23 — Project services run in ashTerm sessions

**Decision.** A project's local services are listed in `.ashterm/services.json` and each one runs in an ashTerm session of its own.

**Why.** Sessions already provide the output, process tree, ports, CPU and memory, history and termination. A separate background runner would duplicate all of it and hide the output.

**What follows from it.**

- Services end when ashTerm quits. A command that puts itself in the background (`docker compose up -d`) cannot be followed.
- Stopping starts with Ctrl-C and a wait of up to 12 seconds, so dev servers and containers shut down cleanly.
- Commands found in project files are only suggested; the user adds and starts them.

**Alternatives considered.** `launchd` agents (survive the app, but are hard to observe and clean up) and a hidden process runner. Both rejected.
