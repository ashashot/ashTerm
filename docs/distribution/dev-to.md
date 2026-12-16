# dev.to: draft article (EN)

**Title:** Running a room of AI agents on macOS, and seeing what each one is doing
**Tags:** macos, swift, ai, opensource, productivity
**Canonical URL:** leave empty on dev.to; set it on Hashnode and Medium to this post.
**Cover image:** [IMAGE: three-column window]

---

Running one AI coding agent is easy. Running four is where things fall apart. One
agent is waiting for a permission prompt in a tab you haven't looked at for twenty
minutes. Another is quietly rewriting tests. A third looks stuck. And at the end of the
day you have no idea what they cost.

I built [ashTerm](LINK TO REPO) to fix this. It's a native macOS terminal with one job
beyond being a terminal: it shows what every session and every agent is doing, and it
lets agents work together.

## What you see

The window has three columns:

- **Sessions** on the left, with names and projects.
- **The terminal** in the middle, built on SwiftTerm, with split panes, search and
  shell integration.
- **A live inspector** on the right: process tree, CPU and memory, open ports, git
  branch, and the status of each agent (working, waiting for you, or idle).

Every process started from a session is tracked and ends with it, so nothing stays
running in the background by accident.

For Claude Code the inspector also shows exact token counts, cost, context fill and
subscription limits. Spend reports for the day, week and month can be exported as CSV
or JSON.

## Rooms: agents with roles

The idea that shaped the project is the room. A project is a room where agents have
roles, for example architect, backend, frontend, QA, DevOps or code reviewer. Each role
has instructions and a recommended model, passed to the agent when it starts.

Agents talk through a small CLI that is available inside every session:

```sh
ashterm team                              # who is in the room and who you can write to
ashterm msg backend "The API is ready, you can wire up the client"
ashterm inbox                             # new mail
ashterm vote backend                      # vote for the room lead
ashterm status "Migration 60% done"
```

One agent leads the room. If you have several rooms, their leads are elected by vote.
Each agent gets its own session, and optionally its own git worktree, so two agents
editing the same repository do not overwrite each other's files. You can pause one
agent, a whole room, or the whole project, and a paused agent spends no tokens.

## Under the hood

- Swift 6.2 and SwiftUI for the interface; SwiftTerm for terminal emulation.
- `AshCore` reads processes through `sysctl` and `libproc`, builds the process tree,
  classifies sessions and reads git state.
- Session history lives in a local SQLite database: commands, agent runs and load
  peaks. Nothing is sent to a server.
- The `ashterm` command-line tool uses the same core.

A caveat: agent providers change their log formats, and status detection is the fragile
part. If an agent shows the wrong status for you, an issue with a sample log helps a lot.

## Try it

1. Build from source: open `ashTerm.xcodeproj`, choose the `AshTerm` scheme, and sign
   with your development team. You need the Metal Toolchain component
   (`xcodebuild -downloadComponent MetalToolchain`).
2. Run it with ⌘R, then add a project folder and open a session.
3. Start an agent and watch the inspector.

A release build is on the [releases page](LINK TO RELEASE).

## Feedback welcome

ashTerm is MIT licensed and young. If you run several agents at once, I would like to
know which view you check first, and what you wish the inspector showed. Open an issue
or leave a comment here.

---

**Notes for the editor (remove before publishing):**
- Replace the placeholders and the image.
- Check the feature claims against the CHANGELOG for the release being announced.
