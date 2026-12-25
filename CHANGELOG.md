# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- A running service shows its local domain, such as `shop.local`, and its port separately, when a Caddy on
  this Mac serves the port. Without a domain it still shows `localhost` with the port.
- Agents add the services they create to the project's Services tab themselves, with the new command
  `ashterm services add NAME "COMMAND" [--folder PATH] [--port N]`. The user still starts them.
- A project's Services tab: the commands it needs running locally, with Start, Stop and Restart for each and
  Start all and Stop all, their status, port, CPU and memory, and their output in a terminal. ashTerm suggests
  services from Docker Compose files, `package.json`, Procfiles, Django, Laravel and Rails. The overview shows
  their status, and a service that stops with an error can notify you.
- Settings → Notifications: each event has its own switch for this Mac and for the iPhone, and each device
  has a master switch. Blocked tasks and agent failures, requests for input and agents' messages, usage
  limits and budgets are now separate. Your earlier choices are kept. Menu bar icon moved to General.
- The lead of a room can launch agents itself, if you allow it under Lead Can Launch Agents in the room's
  menu: choose how many may run at once, which agents and which roles. Off by default. Agents that skip
  permissions or have full access are still launched only by you.
- Agents know about the project memory: they read it with `ashterm memory` and suggest entries with
  `ashterm memory add`. A suggestion names its agent and stays private until you share it.
- The project's Memory shows an example of each kind while empty, explains sharing under the ? button, and
  warns when the shared entries come near or pass the 2,000 characters agents get.
- Launch All in a room's header starts its closed agents, and each agent's row has Launch, Pause or
  Resume next to Task.
- A task's assignee can be Nobody: the task waits, with no automatic assignment and no request to the
  project manager or room lead, until you choose an agent. Auto keeps the previous behaviour.
- A click on a notification opens what it is about, on the Mac and in ashTerm Remote: the task in the
  task list, the project chat, the waiting request or the session. Messages agents send you now notify
  the phone too. Update both apps.
- macOS notifications when a task moves to To do or In progress, with their own switch in Settings →
  Notifications. Notifications shown while ashTerm is in front now stay in Notification Center.
- Push notifications to ashTerm Remote while it is closed: task status changes, completions and
  requests for your input. Add an Apple push key in Settings → Remote.
- Roles hold the model, fallback model, effort, execution mode and budget their agents launch
  with; room agents start on the role's model, fall back when it cannot run, and run with the
  role's effort and execution mode.
- Auto-assignment and task recommendations spread work between providers (Claude, Codex,
  Gemini) in proportion to the remaining quota and a per-project weight from the Automation
  menu; a provider whose quota is used up gets no new tasks.
- Sidebar shortcuts from the 2.0 design: Mission Control, Project chat, History and Spending
  report at the top, Settings at the foot.
- Settings → Terminal shows a preview of the chosen theme, font and size.
- Settings → Roles has New role in its header, role tiles and an overflow menu per role;
  Settings → History holds the projects folder and the session history options.

### Changed

- A task's Assignee lists only running agents: those of the chosen room, or of the whole project when no room
  is chosen, on the Mac and in ashTerm Remote. An assignee that is not running stays listed, marked Not running.
- Monitoring costs less while sessions sit idle: the terminal screen is read only when it changes,
  the process-tree walk is linear instead of quadratic, and the watcher reuses its argument buffer.
- A process's listening ports are read at most every few seconds instead of every tick, the git
  status of a folder is cached once for the monitor and the project dashboard together, and the
  history database gains an index so the spending read stops scanning the whole table.

- Automatic assignment, reviews and handovers to a stronger model choose only agents that are running.
  When none fits, the task stays unassigned for the project manager or room lead.
- The task list shows each task's ID, with Copy Task ID in its menu. The newest open tasks and the last
  closed ones come first, on the Mac and in ashTerm Remote; editing a task no longer moves it.
- The project's Monthly budget card shows subscription and API usage of the month side by side, the
  API budget with a warning from 80%, and each agent's share of this month's tokens.
- The project's Resources card shows CPU and memory as colored bars, with each app's share and a
  legend. CPU from 70% of one core is marked High.
- A room's agent rows no longer show tokens; they stay in Usage by agent. In a narrow window an
  agent's status moves under its name.
- The project overview follows the 2.0 design: views, launch button and New room in the
  toolbar; rooms with their agents on the left; details, latest update, budget, limits and
  resources on the right; each pending approval as its own card.
- The project task list follows the 2.0 design: Open and Done cards, one action per row and
  every other action under its overflow menu.
- The project chat follows the 2.0 design: day separators, agents' letters with their role,
  recipient, room and time, your own letters as cards, and a composer card with the recipient.
- New project and Launch agent sheets follow the 2.0 design: icon and title, labelled rows,
  switches, and Cancel with the primary action pinned at the bottom. The active session and
  a separate Git worktree can no longer be chosen together.
- Closed sessions follow the 2.0 design: Output, Timeline and Reopen in the toolbar, a
  timeline of symbol tiles, and a right column with resource peaks, each agent's tokens and
  Resume conversation. Deleting a session from history now asks first.
- First-run screens use the 2.0 texts and look: See what’s running, Bring agents together,
  Start a project, with Get started on the last one.
- The menu bar menu shows each tab's status symbol and 2.0 status word; with no open
  sessions the window offers Launch agent next to New session.
- The session's right column follows the 2.0 design: agent, running time and folder, resources
  with coloured sparklines, processes, open ports, Git with changed files, agents and their
  activity as titled sections instead of a grouped form.
- Sidebar: folders of projects are quiet headers with their project count, a working project
  shows the working glyph instead of a colour-only dot, and Limits remaining can be collapsed.
- Settings use a sidebar of pages (Terminal, Agents, Roles, History, Remote) with page titles,
  Import iTerm2 theme in the Terminal header and sentence-case section titles.
- Add agent and Task sheets use the 2.0 sheet layout; the Task sheet shows the project, room
  and agent path with the agent's status.
- The spending report follows the 2.0 design: stat cards, Cost by day with today highlighted,
  and tables with their own heading row; its window is called Spending report.
- A sidebar search without matches offers Clear search; a plain shell shows its shell in the
  session's right column.
- When the local model server does not answer, the model field shows Couldn’t load models with
  the reason and Try again, keeping the form as it is.
- With no projects and nothing open, the window offers Start your first project with New
  session and New project.

### Removed

- The built-in Uzu model server and its switch in Settings → Agents. Local models run through Ollama or
  LM Studio. If you used Uzu, choose a model again; the ones it downloaded stay in `~/.cache/mirai/models`.

### Security

- The phone remote's pairing token moved from the preferences file to the Keychain; paired phones stay
  paired. The remote no longer accepts the token in a link's query.

### Fixed

- `ashterm inbox` no longer silently drops the beginning of a letter longer than the old display
  limit: the whole unread part is handed over and the read mark moves to its end, so nothing is
  lost between two reads.
- An empty task list shows No tasks yet and its New Task button in the middle, not at the left edge.
- An agent that could not be saved to its room no longer leaves its session running.
- About and Finder show the real version again: it had stayed at 0.25.0 (77) through three updates.
- Changing a task no longer drops the files attached to it.
- A task's row no longer shifts or squeezes its action buttons when the task changes status.
- The Description and Result fields of a task grow with their text up to a limit and then scroll, so
  long text fits and the Save and Cancel buttons stay on screen.
- ashTerm Remote no longer closes right after you tap a notification.
- ashTerm Remote registers for push notifications again within a minute when the Mac is updated or its
  push key changes, without reopening the app.
- The monthly budget field no longer clears the project budget when it has focus at launch.

### Added

- ashTerm Remote shows the remaining Claude, Codex and Gemini limits on its Mac tab.
- Native macOS terminal with a three-column layout: sessions, terminal, and a live
  session inspector.
- AI agent awareness: tracks Claude Code, Codex CLI, and Gemini CLI — status, tokens,
  cost, and context usage (exact token/cost accounting for Claude Code).
- Project rooms: coordinate multiple agents with roles, inter-agent mail, and lead
  elections; leads can see and reach other rooms.
- Session history stored locally (SQLite) with a timeline of commands, agent runs, and
  load peaks.
- Resource monitoring per session: CPU, memory, open ports, and git status.
- Process tree with kill actions and port visibility.
- Spending reports (day / week / month) with CSV and JSON export.
- `ashterm` CLI inside every session (`notify`, `name`, `run`, `agents`, `projects`,
  `team`, `inbox`, `msg`, `vote`, `status`).
- Open-source packaging: MIT license, README (EN/RU), CONTRIBUTING, Code of Conduct,
  security policy, and issue / pull-request templates.
- First-run onboarding: three screens that introduce sessions, agent rooms, and
  starting a project (skippable).
- "Waiting for you" on the project dashboard: every agent of every room that shows a
  permission menu or asks for attention, with Approve, Reject and Open.
- Fallback to a local model: when an agent's subscription window or API quota runs out,
  ashTerm restarts it on the local model (Ollama / LM Studio), resuming its Claude
  conversation, and tells the agent and the user; per-project switch and "Switch Back"
  on the dashboard.
- Clean start after a restart: the sidebar opens with a single new session instead
  of reopening the previous run's sessions.
- Bulk relaunch of room agents — "Launch all agents" for a whole project or one
  room; every agent starts again on the role and model it was stopped on.

### Notes

- Requires macOS 27 or later.
- A signed, notarized DMG release and auto-update are planned for a later step.

[Unreleased]: https://github.com/ashashot/ashTerm/compare/HEAD...HEAD
<!-- Replace HEAD with the first tagged release (e.g. v0.2.0...HEAD) once tagged. -->