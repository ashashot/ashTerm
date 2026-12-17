# ashTerm 2.0 · placement of existing features

Proposal for features that the 40 approved views do not show. It adds views and does not change the approved ones. All data is sample data. Geometry, tokens, focus and keyboard rules come from [SPEC-2.0](SPEC-2.0.md).

| View | Dark | Light |
|---|---|---|
| 41 · Tasks | [41](41-tasks.png) | [light](light/41-tasks.png) |
| 42 · Request changes | [42](42-task-changes.png) | [light](light/42-task-changes.png) |
| 43 · Project actions and resources | [43](43-project-actions.png) | [light](light/43-project-actions.png) |

## Project toolbar
- Tabs: **Overview | Tasks | Chat | Memory**, one native segmented control, same stored selection (`projectTab`).
- Trailing: launch split button (**Claude Code ▾**), **New room**, **⋯**. The primary click launches the default preset. The menu holds Continue last conversation, the presets, Open a session in the folder and Show in Finder.
- **⋯** keeps every other project, room and agent action.
- Narrow window: move New room, then the launch button, into ⋯. Tabs stay visible.

## Overview
- Header actions: **Launch all agents** (only while some agent is closed), then **Pause project / Resume project**.
- Resources is the last card of the right column: CPU, memory, disk with Calculate, three top apps, Show all sessions. Its help texts and Cancel for a running scan stay. In one-column layout it follows the limits card.

## Tasks
- Header: title, counts, **Automation** menu (the four existing toggles), voice task (mic), **Copy brief**, **New task** (primary).
- Two cards, **Open** and **Done**, in the existing sort order.
- Row: status glyph and status word, title, room / assignee, cost and limit, then Result (or description when there is no result). Two lines at most.
- One visible action per row, only when it applies: To do with a worktree branch: **New worktree agent…**; In progress and the agent is not running: **Resume agent** (disabled with a reason when paused); Done: **Request changes…**.
- **⋯** and the context menu hold the same full list: the action above, Request review ▸, and the statuses.
- Click or Return on a row opens the editor. ⋯ and the row action are separate Tab stops of at least 32 × 32.
- VoiceOver row label: title, status, assignee, cost, result.

## Task editor
Same sheet as view 11. Fields: Title, Description, Room, Assignee, Budget, Status, Result, earlier requested changes. Request changes (view 42) hides Status and focuses “What should change?”. Scroll the body and pin the actions. The changed-elsewhere warning with Reload and Overwrite sits above the actions.

## Memory
Page header “Project memory” above the existing editor, same content width and insets as Tasks. No new behavior.

## States
| State | Tasks |
|---|---|
| Loading | Keep the last rows. Inline spinner “Loading tasks…” next to the counts. |
| Empty | “No tasks yet”, “Create a task and optionally assign it to a room or an agent.”, New task. |
| Load error | Warning glyph, reason and Retry above the cards. Copy brief disabled. |
| Changed elsewhere | Refresh the list and show the reason in the same place. |
| Long text | Title wraps to two lines. The row action moves below the text when space runs out. |

## Sidebar (words only)
- **Mission Control**: first row of the top group, above Project chat.
- **Folder groups**: a non-selectable disclosure header (MBX Solutions) with the session count trailing; projects indent 16.
- **Limits remaining**: keep above New session, under the scrolling list; rows Claude / Codex / Gemini with the value in text next to each bar; collapsible.
- **Project activity dot**: replace the colour-only dot with the working glyph and help text “Working”.
