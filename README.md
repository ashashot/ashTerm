# ashTerm

**Command center for your AI agents.** A native macOS terminal that shows what is
running in every session — processes, resources, ports, git, and AI agents — and lets
you run a whole room of them with roles, mail, and cost tracking.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![macOS](https://img.shields.io/badge/macOS-27%2B-black)
![Swift](https://img.shields.io/badge/Swift-6.2-orange)

<!-- DEMO: designer to add docs/demo.gif (room of agents in action) -->

> Russian version: [README.ru.md](README.ru.md) · Specification: [docs/SPEC.md](docs/SPEC.md)

## What it does

- **Three columns, one window.** Sessions on the left, terminal in the middle, a live
  inspector on the right: processes, CPU/RAM, open ports, git branch, agents and their
  status.
- **AI agents, first class.** Launch and watch Claude Code, Codex CLI, and Gemini CLI —
  including on local models (Ollama, LM Studio). See which agent is working, waiting for
  you, or idle, at a glance.
- **Rooms of agents.** Give each agent a role (architect, backend, frontend, QA, …), let
  them mail each other through the app, and vote for a room lead. Pause an agent, a room,
  or the whole project without spending tokens.
- **Tokens and cost.** Exact token counts and cost for Claude Code, context fill, and
  subscription limits. Daily / weekly / monthly spend reports with CSV and JSON export.
- **Nothing gets lost.** Every process started from a session is tracked and terminated
  with it. Full session history is stored locally (SQLite) with a timeline of commands,
  agent runs, and load peaks.
- **A real terminal.** SwiftTerm emulation, split panes, shell integration (OSC 133),
  search, profiles, light/dark themes, menu bar item, and an `ashterm` CLI inside every
  session.

## Rooms: agents with roles

A project is a room where agents live with different roles. Each role has its own
instructions and recommended model, written once and passed to the agent at launch.

- Built-in roles: architect, backend, frontend, QA, DevOps, code reviewer, technical
  writer, security, and project manager. You can also add your own roles.
- Agents communicate only through the app: `ashterm msg`, `inbox`, `team`. The project
  chat shows every message and your messages to the agents.
- One agent leads the room; if there are several rooms, the leads are elected by vote.
- Each agent runs in its own session, optionally in its own git worktree, so they do not
  get in each other's way.

### Project tasks

See the [feature handbook](docs/HANDBOOK.md) for automation settings, voice tasks,
rooms, roles, and the CLI reference.

Open **Tasks → New Task** on the Mac project dashboard. Enter a title, add a
description and choose a status. Room and assignee are optional. If you select
both, the agent must belong to that room.

An assigned task goes directly to the agent. For unassigned work, ashTerm asks
one **Project Manager** to distribute it. Without a manager, the room lead takes
over. For unassigned project-wide work, one lead gets the distribution notice when
there is no manager. Task changes also notify the relevant room leads. Notices
wait until the recipient's session is ready.

Agents use `ashterm tasks` to list their work and `ashterm tasks ID` for details.
Managers can manage the whole project. Leads can manage their room's work and
unassigned project-wide tasks. Other agents can read and edit their own tasks.

```sh
ashterm tasks ID assign NAME          # manager or lead
ashterm tasks ID status inProgress    # todo, inProgress, blocked, done
ashterm tasks ID rework "Add a test for empty input"
```

Notes on accuracy: Codex and Gemini do not report their own status — "waiting for a task"
is detected by a screen that has been silent for five seconds. Tokens, cost, and limits are
counted for Claude Code only.

## Quick start

ashTerm is built from source (a signed, notarized DMG release is planned).

```sh
# Build and run the app (ad-hoc signed)
scripts/build-app.sh
open build/ashTerm.app

# Core tests
scripts/test.sh

# Debug CLI
swift run ashterm ps --here    # processes of the current session
swift run ashterm agents       # running Claude Code: status, tokens, cost
```

Inside any session the `ashterm` command is available (you, your scripts, or your agents
can call it):

```sh
ashterm notify "tests passed"      # macOS notification + "waiting for you" mark
ashterm name "API refactor"        # session name in the sidebar
ashterm run --split "npm run dev"  # run in a neighboring pane
ashterm agents                     # Claude Code: status, tokens, cost
ashterm projects [~/Sites]         # projects and folder groups, like the sidebar
```

## Build with Xcode

You need Xcode with the Metal Toolchain component
(`xcodebuild -downloadComponent MetalToolchain`). If `xcode-select` points to Command Line
Tools, set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

Open the project: `open ashTerm.xcodeproj` (scheme `AshTerm`, sign with a development
team, ⌘R runs with the debugger). The project file is generated from `project.yml`: after
changing settings or the file set, run `xcodegen generate`. On the first build Xcode will
ask you to trust the SwiftTerm plugin — allow it.

## Structure

| Path | What's there |
|---|---|
| `Sources/AshCore` | Core: processes (sysctl/libproc), tree, sessions, classification, git |
| `Sources/AshTermApp` | App: SwiftUI, three columns, SwiftTerm |
| `Sources/ashterm` | Debug CLI over the core |
| `Tests/AshCoreTests` | Core tests |
| `iOS` | Companion iPhone/iPad remote app ([iOS/README.md](iOS/README.md)) |

## Contributing

Contributions are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) and the
[code of conduct](CODE_OF_CONDUCT.md). Good first issues are labeled
`good first issue`.

## Author

Created and maintained by **Ashot Mirzoian** ([@ashashot](https://github.com/ashashot)).

## License

Released under the MIT License. See [LICENSE](LICENSE).