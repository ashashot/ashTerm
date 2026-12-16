# Reddit: post drafts per subreddit

Check each subreddit's sidebar and self-promotion rule on the day of posting. Post
once per subreddit, with a different angle each time. Disclose that you are the author.

---

## r/macapps

**Title:** ashTerm: free, open-source terminal for macOS that shows all your running processes, ports and AI agents

**Body:**

I'm the author. ashTerm is a native macOS terminal (SwiftUI, SwiftTerm) that puts
everything about your sessions in one window: sessions on the left, terminal in the
middle, and a live inspector on the right with processes, CPU/RAM, open ports, git
branch and the status of any AI agent running in the session.

- Every process started from a session is tracked and ends with it.
- Split panes, search, profiles, light/dark themes, menu bar item.
- Session history is stored locally (SQLite).
- MIT license. Requires macOS 27 or newer.

Screenshot: [IMAGE]
Repo / download: [LINK]

Happy to answer questions, and feedback on what's missing is very welcome.

---

## r/ClaudeAI

**Title:** I built a macOS terminal that shows what each Claude Code session is doing: status, tokens, cost, context fill

**Body:**

I'm the author. I kept losing track of several Claude Code sessions, so I built ashTerm,
a native macOS terminal. For each Claude Code session it shows:

- whether the agent is working, waiting for you, or idle;
- exact token counts and cost, plus context fill and subscription limits;
- the processes and ports the session has started.

Spend reports by day, week and month can be exported as CSV or JSON. It is free and
MIT-licensed. It also tracks Codex CLI and Gemini CLI.

Repo / download: [LINK]

I'd like to know which numbers you actually look at, so I know what to show first.

---

## r/LocalLLaMA (or r/ollama)

**Title:** Running coding agents on local models? A macOS terminal that shows their status next to your processes and ports

**Body:**

I'm the author of ashTerm, a native macOS terminal for running AI agents. It has
first-class support for local models through Ollama and LM Studio: the inspector shows
the agent's status, the processes it started, and open ports, so you see what a local
agent is doing without digging through logs.

It's free and open source (MIT). Questions about local-model setups are especially
welcome; that's where I need the most feedback.

Repo / download: [LINK]

---

## r/commandline

**Title:** ashTerm: a macOS terminal with an `ashterm` CLI inside every session (notify, run, msg, agents, projects)

**Body:**

I'm the author. ashTerm is a native macOS terminal, and every session gets an `ashterm`
command. Some examples:

```sh
ashterm notify "tests passed"        # macOS notification + "waiting for you" mark
ashterm name "API refactor"          # rename the session in the sidebar
ashterm run --split "npm run dev"    # run in a neighboring pane
ashterm agents                       # Claude Code: status, tokens, cost
ashterm projects [~/Sites]           # projects and folder groups
```

It's built on SwiftTerm, with shell integration (OSC 133), and the process tree and
ports are tracked per session. MIT licensed, macOS 27+.

Repo / download: [LINK]

I'd like feedback on the CLI design in particular: what would you expect `ashterm` to do?
