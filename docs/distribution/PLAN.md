# ashTerm: distribution plan and site list

Status: draft for review by the Doc room (task 23a3c1f4).
Articles for each site live next to this file in `docs/distribution/`.

## 1. What we are announcing

**ashTerm: command center for your AI agents.** A native macOS terminal that shows
every running session (processes, CPU/RAM, ports, git, AI agents) and lets you run a
room of agents with roles, inter-agent mail, lead elections and cost tracking.

Facts we can state today (from README, CHANGELOG, LICENSE):

- Native macOS app, macOS 27+, Swift 6.2, SwiftUI + SwiftTerm.
- Tracks Claude Code, Codex CLI and Gemini CLI, including local models (Ollama, LM Studio).
- Rooms of agents with roles, `ashterm msg / inbox / team / vote` CLI.
- Local session history in SQLite; spend reports with CSV and JSON export.
- MIT license, open source, EN/RU README, CONTRIBUTING, Code of Conduct.
- Author: Ashot Mirzoian (GitHub: ashashot).

## 2. Blockers to fix before any launch

Posting now would send people to a source-only repo that needs Xcode, an Apple
development team and the Metal Toolchain. Most readers will bounce. Before the launch
day we need:

1. **A signed and notarized release.** A `.dmg` (or `.zip`) on GitHub Releases, so a
   reader can run the app without Xcode. Owner: Programmer / DevOps. Blocking.
2. **A short install section** in README: download, first run, Gatekeeper note.
3. **A demo asset.** README has a `docs/demo.gif` placeholder. A 20–30 s clip of a room
   of three agents talking through `ashterm msg` is the single best marketing asset.
   Owner: Designer.
4. **A landing page or at least a clean README header** with a link to the release,
   the demo and the license. Links in every article point here.
5. **Answers to "why not iTerm2 / Warp / Ghostty?"** Drafted in the articles below;
   the Technical Writer should check the wording.

Until blocker 1 is done, we can prepare articles and submit to directories that do
not require a binary (awesome lists), and schedule the rest.

## 3. Audience

| Segment | What they care about | Where they are |
|---|---|---|
| Developers who already use Claude Code / Codex / Gemini CLI | Seeing what agents do, cost, not losing processes | Hacker News, Reddit, dev.to, X |
| Mac power users and terminal fans | Native app, speed, splits, shell integration | r/macapps, r/commandline, MacUpdate, AlternativeTo |
| Local-LLM users (Ollama, LM Studio) | Running agents on their own hardware | r/LocalLLaMA, r/ollama |
| Russian-speaking developers and founders | A product from a Russian-speaking author, in their language | Habr, vc.ru, Telegram dev channels |
| Indie makers and AI-tool early adopters | Launch day, feedback, a maker story | Product Hunt, Indie Hackers |

## 4. Site list and priority

Priority 1 is launch week. Priority 2 is week two. Priority 3 is evergreen directories
that can be done any time.

| # | Site | Language | Format | Article file | Priority | Notes |
|---|---|---|---|---|---|---|
| 1 | Hacker News | EN | "Show HN" post | `hacker-news.md` | 1 | One shot. Post on a weekday, Tue–Thu, ~15:00–17:00 UTC. Be in the thread to answer. Link to the repo, not the landing page, if the app is open source. |
| 2 | Habr (habr.com) | RU | Long article (hub: Разработка / macOS) | `habr.md` | 1 | Russian audience, strong on technical detail. Publish with the demo gif and an install section. |
| 3 | vc.ru | RU | Short launch post (hub: Продукты / Разработка) | `vc-ru.md` | 1 | Story of the author and the problem. Keep it short and personal. |
| 4 | Reddit: r/macapps | EN | Post with screenshot / gif | `reddit.md` | 1 | Check the sub's self-promo rule before posting. Post as the maker, say it is free and open source. |
| 5 | Reddit: r/ClaudeAI, r/LocalLLaMA, r/commandline | EN | Short post, adapted per sub | `reddit.md` | 2 | One post per sub, different angle each. Do not cross-post the same text on the same day. |
| 6 | Product Hunt | EN | Launch page with tagline, gallery, maker comment | `product-hunt.md` | 2 | Needs the demo and the release. Launch on a Tuesday, 00:01 PST. |
| 7 | dev.to | EN | Tutorial: "Running a room of AI agents on macOS" | `dev-to.md` | 2 | Cross-post to Hashnode with the canonical link. |
| 8 | Medium | EN | Same story as dev.to, personal tone | `dev-to.md` | 3 | Medium reach is low for new tools; optional. Use the import tool, set canonical URL. |
| 9 | Indie Hackers | EN | Product page + "building in public" post | `directories.md` | 3 | Use the founder story, mention the open-source model. |
| 10 | AlternativeTo | EN | Listing (alternative to iTerm2, Warp, Ghostty) | `directories.md` | 2 | Free listing; add the tags "terminal", "macOS", "AI agents". |
| 11 | MacUpdate | EN | App listing | `directories.md` | 2 | Needs a downloadable release. |
| 12 | GitHub awesome lists (awesome-macos, awesome-terminal, awesome-claude-code) | EN | PR adding a line | `directories.md` | 3 | Follow each list's contribution rules. |
| 13 | Telegram channels for devs and AI tools (RU) | RU | Short text with link | `vc-ru.md` (short version at the end) | 2 | Only channels that allow product posts; ask the owner first. |
| 14 | X / Twitter, LinkedIn | EN / RU | Thread built from the Habr article; 20-second gif | `directories.md` (social section) | 1 | Launch day only. |

Lobste.rs is invite-only. We skip it unless someone with an invite offers to post.

## 5. Timeline (suggested)

- **Week 0 (now):** finish blockers 1–4. Articles reviewed by Technical Writer and
  Designer.
- **Launch day (Tue or Wed):** Show HN, Habr, vc.ru, r/macapps, X and LinkedIn within
  the same 2–3 hours. Product Hunt the same day only if it is ready.
- **Week 1:** r/ClaudeAI, r/LocalLLaMA, r/commandline, dev.to, Telegram channels.
- **Week 2–3:** Product Hunt if not launched; Indie Hackers; directories; awesome-list PRs.
- **Every week after:** one follow-up post with a concrete feature or a user story.

## 6. Rules to check before each post

Rules change often. Check each one on the day of posting:

- **Hacker News:** Show HN posts must be something people can try. The app is now a
  source build, so the post must link to a release or be clearly marked as
  "source available". No voting rings, no asking friends to upvote.
- **Reddit:** most subs require the maker to disclose the link and to take part in
  comments. Read each sub's sidebar. Avoid the same link in several subs in one day.
- **Product Hunt:** one launch per product. Prepare the gallery (5 images) and a
  maker first comment in advance.
- **Habr:** the author must write the article in their own voice. Hubs may ask for
  "no marketing"; keep the text technical and show real screenshots.
- **vc.ru:** product posts go in the "Продукты" section; avoid pure ads.
- **Telegram:** ask the channel owner before posting.

## 7. Messages to keep consistent

- **One-liner:** "ashTerm — a native macOS terminal that shows what your AI agents are
  doing, and lets you run a room of them."
- **Promise:** You see every process, agent, port and dollar in one window.
- **Proof:** the demo gif, the open-source repo, the CHANGELOG.
- **Call to action:** download the release, star the repo, or open an issue with feedback.

Do not promise performance numbers, user counts or certifications we do not have.

## 8. Metrics to track

- Clicks to the release (GitHub release download counter).
- GitHub stars and new issues per day after each post.
- Comments and questions per post (these matter more than upvotes).
- Installs reported in issues and in the Telegram/Habr comments.

Review the numbers one week after launch and update this plan.

## 9. Open questions for the team

1. Do we have a signed and notarized build? Who owns it? (Blocker 1.)
2. Is there a landing page, or do we use the GitHub README as the only page?
3. Who posts from the author account: Ashot Mirzoian only, or also a company account?
4. Should the Russian articles go out under the author's name? (Assumed yes.)
5. Which demo clip do we use? The Designer owns `docs/demo.gif`.
