import AppKit
import AshCore
import SwiftUI

/// A new agent for a room of a project: its role, model and first task.
struct AddAgentSheet: View {
    let projectPath: String
    @State var roomID: String
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var roleID = RoleCatalog.builtin[0].id
    @State private var presetID = "claude"
    @State private var model = ""
    @State private var agentName = ""
    @State private var prompt = ""
    @State private var useWorktree = false
    @State private var branch = "agent/" + Date().formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)", timeZone: .current, calendar: .current))
    @State private var error: String?

    @State private var managingRoles = false

    private var roomIsPaused: Bool {
        store.rooms[projectPath]?.rooms.first { $0.id == roomID }?.isPaused == true
    }

    private var role: AgentRole { store.role(id: roleID) ?? RoleCatalog.builtin[0] }
    private var preset: AgentPreset { AgentCatalog.preset(id: presetID) ?? AgentCatalog.defaultPreset }

    private let roomPresets = ["claude", "claude-skip-permissions", "claude-local", "codex", "codex-local", "gemini", "antigravity"]
        .compactMap { AgentCatalog.preset(id: $0) }

    private var isClaude: Bool { preset.executable == "claude" }

    var body: some View {
        Form {
            Section {
                if let rooms = store.rooms[projectPath]?.rooms, rooms.count > 1 {
                    Picker("Room", selection: $roomID) {
                        ForEach(rooms) { Text($0.name).tag($0.id) }
                    }
                }
                Picker("Role", selection: $roleID) {
                    ForEach(store.roles) { role in
                        Label(role.title, systemImage: role.icon).tag(role.id)
                    }
                }
                .onChange(of: roleID) { _, _ in fillRoleDefaults() }
                HStack {
                    Text(role.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Manage Roles…") { managingRoles = true }
                        .buttonStyle(.link)
                }
                Picker("Agent", selection: $presetID) {
                    ForEach(roomPresets) { Text($0.title).tag($0.id) }
                }
                if !preset.usesLocalModel, isClaude {
                    Picker("Model", selection: $model) {
                        Text("Default").tag("")
                        Text("sonnet").tag("sonnet")
                        Text("opus").tag("opus")
                        Text("haiku").tag("haiku")
                    }
                    .help("Claude Code model for this role. “Default” is your plan's model.")
                } else if !preset.usesLocalModel {
                    TextField("Model", text: $model, prompt: Text("Default"))
                        .help("Model name passed to \(preset.toolName). Leave empty for its default.")
                }
                TextField("Agent name", text: $agentName, prompt: Text(role.id))
                    .help("What the agent is called in the room; its mail is in .ashterm/inbox/<name>.md")
                TextField("First task (optional)", text: $prompt, axis: .vertical)
                    .lineLimit(2...5)
                Toggle("In a separate git worktree", isOn: $useWorktree)
                    .help("A new branch and folder next to the repository: agents do not get in your way or each other's.")
                if useWorktree {
                    TextField("Branch", text: $branch)
                    Text("Folder: \(Format.abbreviatePath(projectPath))-\(GitInspector.branchName(branch).replacingOccurrences(of: "/", with: "-"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                AgentPresetOptions(preset: preset)
                if roomIsPaused {
                    Label("The room is paused: resume it to add an agent.", systemImage: "pause.circle")
                        .foregroundStyle(.orange)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            Section {
                Text("Role instructions are written once and passed to the agent at every launch, together with the room's mail rules.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: presetID) { _, _ in fillModel() }
        .frame(width: 560)
        .navigationTitle("New Agent · \(URL(fileURLWithPath: projectPath).lastPathComponent)")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add and Launch") { add() }
                    .disabled(roomIsPaused)
                    .help(roomIsPaused ? "The room is paused: resume it first" : "")
            }
        }
        .sheet(isPresented: $managingRoles, onDismiss: rolesChanged) {
            NavigationStack {
                RolesView()
                    .frame(width: 560, height: 540)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { managingRoles = false } }
                    }
            }
            .environment(store)
        }
        .onAppear {
            fillRoleDefaults()
        }
    }

    /// A fresh role brings its name and model; a hand-typed name stays.
    private func fillRoleDefaults() {
        if agentName.isEmpty || store.roles.contains(where: { $0.id == agentName }) {
            agentName = role.id
        }
        fillModel()
    }

    /// Roles suggest Claude models, which mean nothing to other agents.
    private func fillModel() {
        model = isClaude ? role.suggestedModel ?? "" : ""
    }

    /// The chosen role may have been edited or deleted.
    private func rolesChanged() {
        if store.role(id: roleID) == nil { roleID = RoleCatalog.builtin[0].id }
        fillRoleDefaults()
    }

    private func add() {
        error = nil
        // The free name first: the instructions and the mailbox must carry the same one.
        let base = RoomStore.sanitize(agentName.trimmingCharacters(in: .whitespaces).isEmpty ? role.id : agentName)
        let name = RoomStore.uniqueName(project: projectPath, base: base)
        do {
            let instructions = try RoleLauncher.prepare(project: projectPath, role: role, agentName: name,
                                                          roomName: store.rooms[projectPath]?.rooms.first { $0.id == roomID }?.name ?? Room.main.name)
            var target = projectPath
            if useWorktree {
                target = try GitInspector.addWorktree(repository: projectPath, branch: branch)
            }
            let command = preset.command(prompt: prompt, model: model, instructions: instructions,
                                         arguments: try RoleLauncher.roomArguments(for: preset))
            let session = store.launch(command: command, in: target)
            _ = try RoomStore.addAgent(project: projectPath, name: name, roleID: role.id, presetID: preset.id,
                                       model: preset.usesLocalModel ? LocalModels.model : (model.isEmpty ? nil : model),
                                       worktree: useWorktree, directory: target,
                                       sessionID: session.id,
                                       task: prompt.trimmingCharacters(in: .whitespaces).isEmpty ? nil : prompt,
                                       roomID: roomID)
            store.changeRoster(projectPath) {}
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// One agent of the room, with its live status and the controls over it.
struct RoomAgentRow: View {
    let agent: RoomAgent
    let projectPath: String
    let onDelete: () -> Void
    @Environment(SessionStore.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: store.role(id: agent.roleID)?.icon ?? "cpu")
                .foregroundStyle(.purple)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(agent.name)
                    if store.rooms[projectPath]?.isLead(agent) == true {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                            .help("Room lead: talks to other rooms")
                    }
                    if agent.worktree {
                        Image(systemName: "arrow.triangle.branch")
                            .foregroundStyle(.secondary)
                            .help("Works in its own git worktree")
                    }
                    RoomStatusBadge(activity: store.activity(of: agent))
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let session = store.session(for: agent), session.billsByAPI, let cost = session.agentCostUSD {
                Text(Format.dollars(cost))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .help("Spent by the agent at API prices")
            }
            if store.session(for: agent) != nil {
                Button("Session", systemImage: "terminal") { focus() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Go to the agent's session")
            } else {
                let problem = store.relaunchProblem(agent, project: projectPath)
                if store.canResume(agent) {
                    Button("Resume Conversation", systemImage: "arrow.uturn.backward.circle") {
                        store.relaunch(agent, project: projectPath, resume: true)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(problem != nil)
                    .help(problem ?? "The session is closed: start a new one and carry on with the agent's last conversation")
                }
                Button("Start New Session", systemImage: "arrow.clockwise.circle") {
                    store.relaunch(agent, project: projectPath)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(problem != nil)
                .help(problem ?? "The session is closed: start a new one with the same role, model and room")
            }
            let pausedAlone = agent.isPaused == true
            let pausedWithRoom = store.rooms[projectPath]?.room(of: agent)?.isPaused == true
            Button(pausedAlone ? "Resume" : "Pause", systemImage: pausedAlone ? "play.fill" : "pause.fill") {
                store.setPaused(!pausedAlone, agent: agent, project: projectPath)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(pausedWithRoom || (store.session(for: agent) == nil && !pausedAlone))
            .help(pausedWithRoom ? "The whole room is paused" : pausedAlone ? "Resume work" : "Pause: processes freeze and no tokens are spent")
            Button("Appoint as Lead", systemImage: "star") { store.appoint(agent, project: projectPath) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(store.rooms[projectPath]?.isLead(agent) == true)
                .help("Appoint as the room lead")
            Button("Task", systemImage: "text.badge.plus") {
                store.presentedSheet = .roomTask(projectPath, agent.id)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("A new task into the agent's session")
            Button("Delete", systemImage: "trash", action: onDelete)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Remove from the room and end its session")
        }
    }

    private var detail: String {
        var parts = [store.role(id: agent.roleID)?.title ?? agent.roleID]
        if let model = agent.model, !model.isEmpty { parts.append(model) }
        if let task = agent.task, !task.isEmpty { parts.append("doing: \(task)") }
        return parts.joined(separator: " · ")
    }

    private func focus() {
        guard let session = store.session(for: agent) else { return }
        store.sidebarSelection = session.id
    }
}

/// The dot and the words describing what the agent of a room is doing.
struct RoomStatusBadge: View {
    let activity: RoomActivity

    var body: some View {
        StatusLabel(style: DesignTokens.StatusStyle(activity), emphasized: activity == .needsAttention)
            .font(.caption)
    }
}

/// A status as 2.0 shows it: the colored symbol and the word in the primary text color,
/// so the meaning never rides on color alone.
struct StatusLabel: View {
    let style: DesignTokens.StatusStyle
    var emphasized = false

    var body: some View {
        Label {
            Text(style.title)
                .foregroundStyle(.primary)
                .fontWeight(emphasized ? .medium : .regular)
        } icon: {
            Image(systemName: style.symbol)
                .foregroundStyle(style.color)
        }
        .lineLimit(1)
    }
}

/// The status symbol on a tinted square, as in the session inspector and docs/mockups/34-states.png.
struct StatusTile: View {
    let style: DesignTokens.StatusStyle
    var size: CGFloat = 24

    var body: some View {
        Image(systemName: style.symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(style.color)
            .frame(width: size, height: size)
            .background(style.color.opacity(0.16), in: .rect(cornerRadius: DesignTokens.Radius.badge))
            .accessibilityLabel(style.title)
    }
}

/// A new task for one agent of the room: typed into the agent's session, as if you typed it.
struct RoomTaskSheet: View {
    let projectPath: String
    let agentID: String
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var task = ""
    @State private var resume = true

    private var agent: RoomAgent? {
        store.rooms[projectPath]?.agents.first { $0.id == agentID }
    }
    private var session: TerminalSession? {
        agent.flatMap { store.session(for: $0) }
    }
    /// A task can only reach an agent that is still running in its session.
    private var canSend: Bool {
        guard let session else { return canRelaunch }
        return !session.summary.jobs.isEmpty && !session.isFrozen
    }
    /// A closed agent is started again with the task as its first prompt.
    private var canRelaunch: Bool {
        guard let agent, session == nil else { return false }
        return store.relaunchProblem(agent, project: projectPath) == nil
    }

    var body: some View {
        Form {
            if let agent {
                LabeledContent("Agent", value: agent.name)
                LabeledContent("Role", value: store.role(id: agent.roleID)?.title ?? agent.roleID)
                RoomStatusBadge(activity: store.activity(of: agent))
            }
            TextField("Task", text: $task,
                      prompt: Text("For example: add tests for the /users API and fix what fails"),
                      axis: .vertical)
                .lineLimit(2...6)
            if let session {
                if session.summary.jobs.isEmpty {
                    Label("The agent in this session has already exited: the text would go to the shell. Open the session and restart the agent.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            } else if let agent {
                if let problem = store.relaunchProblem(agent, project: projectPath) {
                    Label("The agent's session is closed and cannot be started. \(problem).", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.callout)
                } else {
                    Label("The agent's session is closed: a new one starts with the same role and gets this task.",
                          systemImage: "arrow.clockwise.circle")
                        .font(.callout)
                    if store.canResume(agent) {
                        Toggle("Continue the agent's last conversation", isOn: $resume)
                    }
                }
            }
            Text(session == nil ? "The task becomes the agent's first prompt." : "The task is typed into the agent's session like ordinary input.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .navigationTitle("Task · \(agent?.name ?? "")")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(session == nil ? "Start and Send" : "Send") { send() }
                    .disabled(!canSend || task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func send() {
        guard canSend else { return }
        guard let session else {
            if let agent, store.relaunch(agent, project: projectPath,
                                         resume: resume && store.canResume(agent), task: task) != nil {
                dismiss()
            }
            return
        }
        session.runCommand(task)
        store.sidebarSelection = session.id
        dismiss()
    }
}