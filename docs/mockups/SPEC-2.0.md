# ashTerm 2.0 · macOS design handoff

[Gallery](index.html) · [Dark session](31-session.png) · [Light session](light/31-session.png) · [States](34-states.png)

These 40 paired @2x PNGs illustrate existing workflows with sample data. Match the content hierarchy and spacing. Let macOS draw the window, toolbar groups, sidebar material, separators, menus, focus and dialogs. The gray desktop is presentation space. The approved [first study](ashTerm-2.png) shows a possible wallpaper behind the material. Use **31** for implementation constraints.

## Implementation order

| Priority | Screens | Integration |
|---|---|---|
| 1 | 31, 40, 03, 04, 35, 27, 34 | MainView, SessionSidebar, PaneLayoutView, SessionInspector and status bar. 04 continues the inspector below its fold. 40 is the shell after ⌘T. |
| 2 | 01, 02, 33, 39 | ProjectDashboard and ProjectChatView. Keep approvals above rooms. Show stage, Git, spend, account limits and fallback when available. Keep all existing room, election and agent actions in overflow. Filter changes visible mail only. Show the recipient separately. |
| 3 | 08–12, 29, 26 | New project, launch, add agent, task, create/rename room, local model and destructive confirmation. Use native alerts. Keep worktree and existing-session choices mutually exclusive. |
| 4 | 05–07, 37–38 | History, output, timeline and ReportView. Keep the model breakdown below projects, export formats, resume eligibility and subscription labels. History respects the visibility preference. |
| 5 | 13–18, 30, 36 | Settings. 30 and 36 show scrolled sections of Agents and Remote. Keep existing preference keys. QR artwork is inert sample text. In production show a code only when ready. Preserve off, starting, failed, network unavailable and token reset states. |
| 6 | 20–22, 19, 23–25, 28, 32 | Welcome, menu bar, empty and recovery states. 25 illustrates the error pattern inside the local model picker. Keep the user’s current form and values visible. |

**Scope.** Reuse existing commands and data. The title path is static. Spending report refers to the existing report window. Sidebar shortcuts to chat, report and settings, unread counters, a separate history column and a terminal preview in Settings are proposals if they require new behavior. Keep current entry points until approved. No new Usage service. Do not synthesize costs, progress or unread counts. System Open, Save and confirmation panels keep their standard appearance.

**Terminal.** All central prompts, diffs, checks and results are sample CLI output. Preserve SwiftTerm, ANSI, IME, scrollback and text selection. No parsing, custom cards or second input. The first study’s follow-up field and Stop are excluded. If explored later, show only via explicit opt-in on a running agent, focus on click, Return submits a single line, Escape dismisses and returns focus without sending keys. Never infer an interrupt sequence. Preserve ⌘K clear scrollback, ⌘F terminal find, ⌘T shell, ⇧⌘N project, ⇧⌘A launch, ⇧⌘R report, ⌘I inspector and ⌘D / ⇧⌘D splits.

## Geometry in points

- At 1368 × 828 use 248 / flexible 820 / 300. Minimum widths 216 / 480 / 280 plus dividers. Proposed minimum window 720 × 520. Under 980 wide collapse the right inspector first in Auto. In portrait prefer the existing bottom dock if height permits. Bottom 320 high, resize to leave 320 for the terminal. Preserve manual placement and sidebar visibility. On tighter layouts hide the sidebar before clipping input.
- Use existing spacing 4, 8, 12, 16, 24, 32. Sidebar inset 16, rows 36 or 56 with subtitle. Card gap 12, padding 16. Radius 10 for controls and cards, 6 for badges. Native geometry wins for chrome. Terminal inset **16** on every side. Settings and sheets scroll vertically with pinned actions. Stack field labels and approval actions when space runs out.
- SF Pro 12 caption, 13 metadata, 14 controls, 15 body, 16 emphasized row, 18 section, 24 page, 26 display. Regular text, medium labels, semibold headings. SF Mono 15 default proposal, native cell metrics, no extra leading. Recalculate cells after user font changes. Never force the sample row count.
- One line and tail truncation for sidebar names, middle truncation for paths. Provide full values in help and accessibility labels. Wrap questions, errors and chat text without limits. Move badges below long titles. Keep buttons reachable with long names and 200% text.

## Semantic references

Use system colors dynamically. Reference sRGB values below include trailing alpha when applicable. Prefer actual accent, increased contrast and selected text colors. Use secondary text only where contrast permits.

| Token | Light | Dark | Source |
|---|---|---|---|
| background | FFFFFF | 1E1E1E | windowBackgroundColor |
| surface | F6F6F6 | 282828 | underPageBackgroundColor |
| surfaceRaised | FFFFFF | 1E1E1E | controlBackgroundColor with separator |
| separator | 0000001A | FFFFFF1F | separatorColor |
| textPrimary | 000000D8 | FFFFFFD8 | labelColor |
| textSecondary | 0000007F | FFFFFF8C | secondaryLabelColor, promote small text to primary as needed |
| accent | 0088FF | 0091FF | controlAccentColor, default blue |
| danger | FF383C | FF4245 | systemRed and destructive role |
| working · Working | 34C759 | 30D158 | waveform |
| attention · Needs you | FF8D28 | FF9230 | exclamationmark.circle.fill |
| waiting · Waiting for input | CB30E0 | DB34F2 | clock |
| paused · Paused | FFCC00 | FFD600 | pause.fill |
| closed · Exited | 00000042 | FFFFFF3F | stop.circle |
| closed · Not running | 00000042 | FFFFFF3F | circle.dashed |

Pair every status glyph with a primary label. Use “Needs approval” only for a known pending request. Use secondary or primary glyphs if status colors lack contrast. Keep chart labels and numeric values visible.

### Terminal reference palette

Keep ThemeLibrary.system backgrounds and text. Preserve imported themes, Pro and Solarized. The optional ANSI ramp below derives from system hues adjusted toward the label color. It is a preview for review before changing any defaults. Preserve existing xterm behavior for users who rely on ANSI background colors. Check reverse video and explicit foreground/background pairs separately.

| Channel | Light | Dark |
|---|---|---|
| Background / foreground | FFFFFF / 1A1A1A | 1E1E21 / E6E6E6 |
| Cursor / selection | 1A1A1A / 0088FF at 20% | E6E6E6 / 0091FF at 24% |
| ANSI 0–7 | 1A1A1A D93033 22833B 8A6E00 0072D6 BB2CCE 007D97 727276 | 98989D FF4245 30D158 FFD600 0091FF DD3EF3 3CD3FE D8D8D8 |
| ANSI 8–15 | 161616 B02729 1C692F 705A00 005CAD 9824A8 006479 5C5C60 | A6A6AB FF7B7D 4DD76F FFDC24 3BAAFF E777F6 57D9FE DDDDDD |

Minimum computed ANSI foreground contrast on the corresponding base is 4.75 in Light and 4.79 in Dark. Selection uses system selected text and background when possible. Keep block cursor text inverted.

## Interaction and acceptance

| State | Sidebar | Buttons and fields |
|---|---|---|
| Hover | Subtle label tint 6%, preserve selection | Native highlight, help on icon controls, I-beam over editable text |
| Selected | Native selection, preserve inactive selection | Native pressed state or text selection |
| Focus | System focus ring distinct from selection | Unclipped native ring, allow 4 pt clearance |
| Disabled | Explain paused or unavailable actions | Native disabled style and reason, suppress repeat submission |
| Loading | Keep last content, show progress only while pending | Inline spinner with verb, keep width and draft |
| Error | Retain selection, display reason and retry | Warning symbol and wrapping text next to field, preserve input |
| Empty | Distinguish no projects, no sessions and no matches | Offer relevant action, disable empty send and export |

Use SF Symbols and accessible names. Aim for 32 × 32 hit areas on custom controls. Test Full Keyboard Access, Tab and Shift-Tab, arrow navigation, Space activation, Return for safe defaults, Escape for cancel, focus restoration and VoiceOver. Keep destructive actions out of the default Return path. Retain terminal key handling when it has focus. Use the existing 0.15 s status fade only. Disable it with Reduce Motion. Substitute opaque surfaces with Reduce Transparency. Check both appearances at minimum and default sizes. Static previews do not exercise runtime behavior.
