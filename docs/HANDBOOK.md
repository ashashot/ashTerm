# ashTerm feature handbook

This guide uses the English labels in the macOS app. Open a project from the sidebar to reach its dashboard. Run room and task commands from an ashTerm session attached to a project agent.

- [Tasks](#tasks)
- [Automation settings](#automation-settings)
- [Voice tasks](#voice-tasks)
- [Copy brief](#copy-brief)
- [Project memory](#project-memory)
- [Services](#services)
- [Rooms](#rooms)
- [Roles](#roles)
- [CLI reference](#cli-reference)

## Tasks

1. Open the project dashboard, choose **Tasks**, then click **New task**.
2. Enter a title and add a description or attachments as needed. Select a room and assignee if you know who should handle the work. If you choose both, the assignee must belong to that room.
3. Use **To Do**, **In Progress**, **Blocked**, and **Done** to track progress. Record the outcome in **Result** before marking the task **Done**.
4. Click the task title to edit it. Use the disclosure arrow in the task row to read the full description and result. For a completed task, **Request changes…** opens a new attempt and keeps the earlier result and the request in **Change history**.

The Tasks tab groups work into **Open**, **Done**, and **Archive**. Each task row shows its task ID and offers **Copy Task ID**. Open tasks are ordered with newest tasks at the top, and **Done** lists the most recently closed tasks first. **Archive done tasks** folds completed tasks away after a configurable number of days. The default is **30 days**. Turn off that setting to show those tasks under **Done** again.

### Assignment and notifications

- A task with an assignee goes to that agent once its dependencies are finished.
- **Assignee** offers **Auto**, **Nobody** and the running agents of the chosen room, or of the whole project when no room is chosen. Paused and closed agents are not listed; an assignee the task already has stays, marked **Not running**. A task set to **Nobody** waits: automation skips it, nobody is asked to distribute it, and agents cannot assign it until you choose an agent.
- If automatic assignment leaves an **Auto** task unassigned, a project manager receives the distribution notice. With no project manager, ashTerm uses the room lead or a project lead for a project-wide task.
- When a task is created, edited, or changes status, ashTerm also queues an update for the lead of its room. If only an assignee is set, ashTerm uses that agent's room. For a task with neither a room nor an assignee, every room lead can receive the update. Queued notices reach agents when their sessions are ready for input.

Project managers can access tasks across the project. Room leads can manage their room's tasks and unassigned project-wide tasks. An agent can read and update work assigned to it. Project managers and room leads can assign work and create subtasks within their scope.

### Notification settings

Open **Settings → Notifications** to choose which events notify you. Tasks, agents, limits and budgets each have their own events, and every event has separate switches for this **Mac** and the paired **iPhone**. A dash marks an event that is not sent to the iPhone. **Notifications on this Mac** and **Notifications on iPhone** turn off everything on that device; the iPhone switches need phone access in **Settings → Remote**.

## Automation settings

Open **Tasks → Automation**. These settings apply to the current project.

| Setting | Default | Behavior |
| --- | --- | --- |
| **Execution mode** | **Auto** | **Auto** allows agents to split tasks ashTerm classifies as complex. **Single Agent** prevents agents from creating subtasks and disables escalation to a stronger model. **Team** allows agents to split any eligible task. In **Auto** or **Team**, repeated requests for changes can transfer the same task to an eligible running agent on a stronger model in the same room. |
| **Delegation depth** | **2** | Caps the number of subtask levels below a top-level task. The available values are **1–8**. A depth of 2 permits children and grandchildren. |
| **Parallel subtasks per task** | **2** | Caps how many direct children of one parent agents can move into **In Progress** at once. The available values are **1–8**. |
| **Auto-assign new tasks** | Off | Picks a suitable running assignee for new unassigned tasks when their dependencies are done. ashTerm considers the task's scope, the role, model fit, open workload, and available provider capacity. A suitable team member must already be running on the roster. If none qualifies, the task goes to a manager or lead for distribution. |
| **Provider capacity** | **1×** per provider | Sets relative weights for **Claude**, **Codex**, and **Gemini** when routing work among comparable candidates in the same room. Options are **1×, 2×, 3×, 4×, 5×, and 10×**. ashTerm adjusts weights using current quota readings when available. A provider with no remaining quota is excluded from automatic selection. |
| **Request review on completion** | Off | When a task changes to **Done**, creates a separate review task for that attempt. ashTerm looks for a suitable running reviewer other than the author and leaves the review unassigned if none is available. Review tasks do not trigger further automatic reviews. |
| **Pause agents at budget limits** | Off | Pauses the affected agent at a task or role limit, or the whole project's agents at the monthly project limit, when reported usage reaches the configured limit. |
| **Resume in-progress work at launch** | Off | On startup, tries to relaunch available agents with an assigned **In Progress** task and no current session. Paused agents and rooms stay paused. At startup, agents with a missing worktree or a pending full-access approval are skipped. ashTerm resumes saved Claude Code conversations when available. Other agents can start in a fresh session. |

Subtask dependencies refer to other children of the same parent. Agents must wait until those dependencies are **Done** before starting the subtask, and must finish the subtasks before closing their parent. The delegation and progress checks apply to agent commands.

### Budget limits

| Limit | Where to set it | What it measures |
| --- | --- | --- |
| Monthly project API budget | **Overview → Monthly budget → API budget, $** | Estimated API spend reported for the project in the current month. |
| Task API budget | Open a task and edit **Task API budget, $** | Estimated API spend recorded while the task is **In Progress**. Usage on a subtask also counts toward every ancestor's budget. Concurrent tasks assigned to the same agent share the recorded spend. |
| Role token budget | **Settings → Roles → Edit → Execution → Token budget** | Reported tokens used by one agent on one task. |

Leave a budget field empty for no limit. Subscription usage is reported in tokens when available and does not count toward API dollar budgets. Usage-based controls depend on the data ashTerm receives from the agent. An exhausted task or ancestor API budget also prevents agents from starting that work or delegating under it, even when automatic pausing is off.

## Voice tasks

1. Open **Tasks** and click the waveform button, **Task from Recording**.
2. Choose **Current Language**, **English**, or **Russian**, then select an audio file. macOS transcribes the recording on the Mac and may download speech assets for that language on first use.
3. Review the draft. The first sentence supplies the title and a longer transcript supplies the description. A recognized agent mention can prefill the assignee and room. Words such as “urgent” can add an **Urgent:** prefix to the title.
4. Edit the draft and save it to create the task. Cancel during transcription or close the draft if you no longer need it.

## Copy brief

Click **Tasks → Copy brief** to copy a plain-text handoff to the clipboard. It contains the project name and latest status note, then up to five of the most recently updated tasks in each status. Each entry has the task ID, assignee, and title. The brief omits archived tasks and appends shared project memory when available. Paste it into a project update or a new agent conversation.

## Project memory

Open **Memory** on the project dashboard to keep a shared record of **Decisions**, **Requirements**, **Problems**, and **Results**. Click **About project memory** (`?`) next to the filter bar for a quick reminder of the sharing rules.

- New entries start private, including suggestions added by agents with `ashterm memory add`. Agent suggestions show `suggested by NAME` in the list; ashTerm does not post a separate notification when an agent adds one.
- Click the circle next to an entry to share it with all agents in the project, and click again to make it private.
- Shared entries are included in `ashterm memory`, at the end of `ashterm team`, and in **Tasks → Copy brief**.
- The shared context is capped at **2,000 characters**, ordered from the most recently changed entries. Entries that do not fit are omitted. The character counter turns orange at 80% of the limit and red when the shared entries exceed it.
- Do not share passwords or keys: shared entries are sent to the agents' model providers.

## Services

Open a project and choose **Services** to run what the project needs locally: a dev server, an API, a database.

1. Click **Add service**, or **Add…** next to a suggestion under **Found in the project**. Suggestions come from Docker Compose files, `package.json`, Procfiles, Django, Laravel and Rails. Nothing starts until you start it.
2. Enter the command and the folder it runs in. The command must stay in the foreground: use `docker compose up` without `-d`.
3. Set **Port** if the service has one. ashTerm then shows **Running** only once the port answers, and links to it. When a Caddy on this Mac serves the port under a local domain, such as `shop.local`, the link shows the domain and the port stands next to it. ashTerm reads the domains from Caddy's admin API on port 2019 or 2020.

| Status | Meaning |
| --- | --- |
| **Starting…** | The command has started; its port does not answer yet. |
| **Running** | The command runs and its port, if set, answers. |
| **Not responding** | The command runs, but the port stopped answering or did not open within a minute. |
| **Exited with code N** | The service ended with an error. **Output** shows why. |
| **Finished** / **Stopped** | The command ended by itself without an error, or was stopped. |

Agents started from ashTerm are told to keep this list complete: they add a service with `ashterm services add` when they create a project or a new service, and it appears in the tab within seconds. They cannot start it from there. Agents that were already running learn the rule when they are launched again.

Each service runs in its own ashTerm session, opened with **Output**. **Stop** presses Ctrl-C, waits up to 12 seconds, then terminates what is left. **Start all** starts every stopped service at once and skips those whose port is already taken. Services stop when ashTerm quits. The list is kept in `.ashterm/services.json`, which is not committed.

## Rooms

Create a room with **New room** in the project toolbar. From **Overview**, click **Add agent** on a room card, choose a role and an agent, and give the agent a name. The launch form can start an agent in a separate Git worktree under `.worktrees/` inside the project.

Use **Chat** on the dashboard to follow messages and write to agents. Agents can message peers in the same room. Between rooms or projects, messages go from lead to lead. A room with one eligible agent treats that agent as its lead. Use **Appoint as Lead** in an agent's menu or **Elect a Lead** in the room's menu. During an election, agents use `ashterm vote NAME`.

By default, room leads cannot start agents. Open **Room Actions → Lead Can Launch Agents…** in a room's menu to allow the room lead to start closed agents or add new ones (`ashterm launch`), and configure the running-agent limit, allowed programs, and allowed roles.

## Roles

Open **Settings → Roles**, or choose **Manage roles…** from the Add Agent form. The catalog includes **Architect**, **Backend Developer**, **Frontend Developer**, **QA Engineer**, **DevOps Engineer**, **Code Reviewer**, **Technical Writer**, **Security Specialist**, **Researcher**, **Analyst**, **Mobile Developer**, **Database Engineer**, **Debugger**, and **Project Manager**. Create a custom role with **New role**, or use **Duplicate** as a starting point.

A role supplies instructions and launch defaults across projects. It can specify a provider, preferred and fallback models, reasoning effort, required capabilities, a per-task token budget, and how many requests for changes to allow before escalation. The role's **Mode** sets **Read-only**, **Write**, or **Review** instructions for the agent. These instructions are passed at launch. Manage tool permissions through the agent's launch options. Changes to role instructions apply the next time an agent launches.

## CLI reference

Use `ashterm help` for the command overview and `ashterm tasks help` for task syntax. Replace uppercase placeholders with actual values. Quote messages and JSON payloads so the shell passes them as a single argument.

### Room commands

| Command | Purpose |
| --- | --- |
| `ashterm team` | Show your room's agents and lead. |
| `ashterm rooms` | List known projects and rooms, including their leads. |
| `ashterm inbox [--all]` | Read new mail or show the complete inbox with `--all`. |
| `ashterm msg NAME "TEXT"` | Message an agent in your room. Leads can address another room's lead by name. |
| `ashterm msg PROJECT/AGENT "TEXT"` | Write from a lead to a lead of another project. Use the project's folder name. |
| `ashterm msg user "TEXT"` | Reply to the user in the project chat. |
| `ashterm vote NAME` | Vote for an agent in your room during a lead election. |
| `ashterm status "TEXT"` | Set the project status shown on the dashboard. Only the room lead may set it when the room has a lead. |
| `ashterm memory` | Show the project memory entries shared by the user. |
| `ashterm memory add KIND "TEXT"` | Suggest a `decision`, `requirement`, `problem`, or `result` entry (up to 2,000 characters). Added as private until the user shares it in **Memory**. |
| `ashterm launch` | Show the room lead's running-agent limit, allowed programs, and allowed roles (when **Lead Can Launch Agents…** is enabled). |
| `ashterm launch NAME` | Start a closed agent in your room (lead). |
| `ashterm launch --new ROLE [PROGRAM]` | Add a new agent with the given role (and optional program) to your room and start it (lead). |

### Task commands

| Command | Purpose |
| --- | --- |
| `ashterm tasks` | List accessible tasks. |
| `ashterm tasks ID` | Show task details. Managers and leads may see assignment candidates and a recommendation. |
| `ashterm tasks ID assign NAME` | Assign the task. Use `-` to clear the assignee. Requires manager or lead permissions. |
| `ashterm tasks ID room ROOM_ID` | Move the task to a room. Use `-` to clear the explicit room. Requires manager or lead permissions. |
| `ashterm tasks ID status STATUS` | Set `todo`, `inProgress`, `blocked`, or `done`. |
| `ashterm tasks ID title "TEXT"` | Change the title. |
| `ashterm tasks ID description "TEXT"` | Change the description. |
| `ashterm tasks ID result "TEXT"` | Record the outcome. Use `""` to clear it. |
| `ashterm tasks ID rework "TEXT"` | Reopen a completed task with a request for changes. |
| `ashterm tasks ID child 'JSON'` | Create a subtask. Requires manager or lead permissions. |
| `ashterm tasks ID report 'JSON'` | Save a structured report as the result. Set the status separately. |

Agents cannot create top-level tasks; only the user creates them (**Tasks → New task** or ashTerm Remote). Managers and room leads can split an open, non-blocked parent task with `ashterm tasks ID child 'JSON'`, subject to the project's **Automation** limits (execution mode, delegation depth, parallel subtasks, and task API budget). When no suitable parent task exists, agents should propose the task to the user with `ashterm msg user "TEXT"`.

A subtask payload requires `goal`, an existing `roleID`, and an `acceptance` array with at least one criterion. Optional fields are `paths`, `context`, `constraints`, `dependencyIDs`, and `checks`. The `checks` are instructions for the assignee. ashTerm does not execute them. A report requires `result` and can also include `changedFiles`, `checks`, `errors`, and `blockers`.

```sh
ashterm tasks PARENT_ID child '{"goal":"Check empty-input behavior","roleID":"qa","acceptance":["Empty input shows the expected message"]}'
ashterm tasks TASK_ID status inProgress
ashterm tasks TASK_ID report '{"result":"Verified the empty-input message","checks":["Confirmed the message with an empty input in the app"]}'
ashterm tasks TASK_ID status done
```

### Terminal and project commands

| Command | Purpose |
| --- | --- |
| `ashterm ps [--here] [--tty NAME] [--watch [SECONDS]]` | Show processes by terminal session. Watch mode refreshes every two seconds by default. |
| `ashterm tree [PID]` | Show a process subtree. Defaults to the calling shell. |
| `ashterm git [PATH]` | Inspect Git status. Defaults to the current directory. |
| `ashterm agents` | Show detected Claude Code instances with status, tokens, and estimated cost. |
| `ashterm projects [ROOT]` | Discover projects under the given root. Defaults to `~/Sites`. |
| `ashterm notify MESSAGE` | From an ashTerm session, post a macOS notification and mark the session as waiting for you. |
| `ashterm name [NAME]` | From an ashTerm session, set its sidebar name. Run it without a name to restore the folder name. |
| `ashterm run [--split] COMMAND` | From an ashTerm session, run a command in a new tab or an adjacent pane. |
| `ashterm layout [AREA ...]` | Scaffold areas in the current project folder. Choices are `app`, `web`, `server`, `database`, `docs`, and `scripts`. The `database` area creates `db/`. |
| `ashterm services` | List the local services of the current project, as in its **Services** tab. |
| `ashterm services add NAME "COMMAND" [--folder PATH] [--port N]` | Add a service to the list, or update the one with that name. It is not started. |
| `ashterm services remove NAME` | Take a service off the list. |
| `ashterm service add NAME` | Create `services/NAME/` in the current project and update `docs/STRUCTURE.md`. |
| `ashterm statusline` | Internal Claude Code integration that consumes status JSON from standard input. |
