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