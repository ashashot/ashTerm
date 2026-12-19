# ashTerm 0.32.1: your AI agents, working as a team

**ashTerm is a native macOS terminal that shows what your AI agents are doing, and lets you run a whole room of them.**

One agent is easy to follow. Five are not: one waits for approval, one is busy, one is stuck, and you do not know what they cost. ashTerm puts all of that in one window.

<!-- Drag social/01-overview.png here in the GitHub release editor -->

## Highlights

- **Rooms of agents.** Give Claude Code, Codex CLI and Gemini CLI agents their own roles. They write to each other through the app, and each room has a lead.
- **Project tasks.** Create tasks, assign them or let a manager or room lead distribute them, and follow them from To Do to Done.
- **Project chat and memory.** See every letter between agents, and choose which decisions and requirements they all get.
- **Spend you can see.** Token counts, cost, context fill and subscription limits for Claude Code, with a monthly budget and CSV/JSON export.
- **A real terminal.** SwiftTerm emulation, split panes, search, themes, and a live inspector with processes, CPU/RAM, ports and git.
- **Local models.** Run agents on Ollama or LM Studio, with automatic fallback when limits run out.
- **From your phone.** ashTerm Remote for iPhone and iPad (build from source) lets you chat with agents and answer approvals on your network.

The full list of changes is in [CHANGELOG.md](https://github.com/ashashot/ashTerm/blob/master/CHANGELOG.md).

## Install

Requires **macOS 27 or newer** and an Apple Silicon Mac. You install the agent CLIs (Claude Code, Codex, Gemini) yourself.

1. Download `ashTerm-0.32.1-macOS.zip` below, unzip it and move `ashTerm.app` to Applications.
2. This build is **not notarized by Apple**, so macOS blocks the first launch. Try to open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. Prefer to build it yourself? Run `scripts/build-app.sh`.

## Good to know

- Tokens, cost and limits are counted for Claude Code only.
- Codex and Gemini do not report their status; ashTerm infers it from screen activity.
- ashTerm is free and open source (MIT). Bug reports and ideas are welcome in Issues.

Created by Ashot Mirzoian.
