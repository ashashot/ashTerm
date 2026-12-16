# Hacker News: Show HN draft

**Title (max 80 chars):**
Show HN: ashTerm – a native macOS terminal that shows what your AI agents are doing

**URL:** [LINK TO REPO or RELEASE]

**Text (optional, only if the post is a link, put this as the first comment):**

Hi HN, I'm Ashot. I run several AI coding agents (Claude Code, Codex CLI, Gemini CLI)
at once, and my terminals became unreadable: one agent waiting for a permission prompt,
one silently working, one maybe stuck, and no idea what they cost.

ashTerm is a native macOS terminal (SwiftUI + SwiftTerm, Swift 6.2, macOS 27+). The
right-hand inspector shows processes, CPU/RAM, open ports, git branch and the status of
each agent. For Claude Code it shows exact token counts, cost and context fill. Session
history is stored locally in SQLite.

The part I'm least sure about, and would like feedback on: "rooms" of agents. A project
is a room where agents have roles (architect, backend, QA, ...). They message each other
through a small `ashterm` CLI inside each session (`ashterm msg`, `inbox`, `team`), and
they elect a lead by vote. Each agent runs in its own session, optionally in its own git
worktree, so they don't clobber each other's files. I haven't seen this shape elsewhere
and I'm not sure people want it. Is it useful, or is it over-engineered?

Things I'd like to hear:
- Is the "what is my agent doing right now" view useful in practice, or do you just
  watch the output?
- Local models (Ollama, LM Studio) are supported as agent backends. How do you run
  agents locally?
- Anything that breaks on your setup: the agent log parsing is the fragile part, and I'd
  rather hear about wrong status detection than guess.

It's MIT licensed. Contributions are welcome; there is a `good first issue` label.

---

**Notes for the team (do not post):**
- Show HN requires something people can try. Do not post until a release or a clear
  "build from source" path exists, and state it in the first comment.
- The author must stay in the thread for the first 2–3 hours and answer every technical
  question. Do not ask anyone to upvote.
- Keep the title factual; no superlatives.
- Re-check the current Show HN guidelines on the day of posting.
