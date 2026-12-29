import AppKit
import AshCore
import CryptoKit
import SwiftUI

/// A new agent for a room of a project: its role, model and first task.
struct AddAgentSheet: View {
    let projectPath: String
    @State var roomID: String
    var linkedTask: ProjectTask? = nil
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

    private let roomPresets = ["claude", "claude-skip-permissions", "claude-local", "codex", "codex-full-access", "codex-local", "gemini", "antigravity"]
        .compactMap { AgentCatalog.preset(id: $0) }

    private var isClaude: Bool { preset.executable == "claude" }

    /// docs/mockups/10-add-agent.png
    var body: some View {
        SheetScaffold(title: "Add agent to \(URL(fileURLWithPath: projectPath).lastPathComponent)",
                      icon: "person.badge.plus", primaryTitle: "Add and launch",
                      primaryDisabled: roomIsPaused, primary: add) {
            if linkedTask?.roomID == nil, let rooms = store.rooms[projectPath]?.rooms, rooms.count > 1 {
                SheetRow("Room") {
                    Picker("Room", selection: $roomID) {
                        ForEach(rooms) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                }
            }
            SheetRow("Role") {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    Picker("Role", selection: $roleID) {
                        ForEach(store.roles) { role in
                            Label(role.title, systemImage: role.icon).tag(role.id)
                        }
                    }
                    .labelsHidden()
                    .onChange(of: roleID) { _, _ in fillRoleDefaults() }
                    Text(role.summary)
                        .font(.system(size: DesignTokens.TextSize.metadata))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Manage roles…") { managingRoles = true }
                        .buttonStyle(.link)
                }
            }
            SheetRow("Agent") {
                Picker("Agent", selection: $presetID) {
                    ForEach(roomPresets) { Text($0.title).tag($0.id) }
                }
                .labelsHidden()
            }
            if !preset.usesLocalModel, isClaude {
                SheetRow("Model") {
                    Picker("Model", selection: $model) {
                        Text("Default").tag("")
                        Text("Sonnet").tag("sonnet")
                        Text("Opus").tag("opus")
                        Text("Haiku").tag("haiku")
                    }
                    .labelsHidden()
                    .help("Claude Code model for this role. “Default” is your plan's model.")
                }
            } else if !preset.usesLocalModel {
                SheetRow("Model") {
                    TextField("Model", text: $model, prompt: Text("Default"))
                        .labelsHidden()
                        .help("Model name passed to \(preset.toolName). Leave empty for its default.")
                }
            }
            SheetRow("Agent name") {
                TextField("Agent name", text: $agentName, prompt: Text(role.id))
                    .labelsHidden()
                    .help("What the agent is called in the room; its mail is in .ashterm/inbox/<name>.md")
            }
            if let linkedTask {
                SheetRow("Task") { Text(linkedTask.title).lineLimit(2) }
            } else {
                SheetRow("First task") {
                    TextField("First task", text: $prompt, prompt: Text("Optional"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(1...5)
                }
            }
            AgentPresetOptions(preset: preset)
            Divider()
            SheetToggle("Use a separate Git worktree", isOn: $useWorktree,
                        help: "A new branch and a folder inside the project (.worktrees): agents do not get in your way or each other's.")
                .disabled(linkedTask != nil)
            if useWorktree {
                SheetRow("Branch") { TextField("Branch", text: $branch).labelsHidden() }
                SheetNote(Format.abbreviatePath(GitInspector.worktreePath(repositoryRoot: projectPath, branch: branch)))
            }
            if roomIsPaused {
                Label("The room is paused: resume it to add an agent.", systemImage: "pause.circle")
                    .foregroundStyle(DesignTokens.Status.attention)
            }
            if let error { SheetError(error) }
            Text("Role instructions are included at every launch, together with the room's mail rules.")
                .font(.system(size: DesignTokens.TextSize.metadata))
                .foregroundStyle(.secondary)
        }
        .onChange(of: presetID) { _, _ in fillModel() }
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
            if let linkedTask, let taskBranch = ProjectHandoff.worktreeBranch(for: linkedTask) {
                useWorktree = true
                branch = taskBranch
            }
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
        guard !store.refuseUnavailable(projectPath) else {
            error = store.roomError
            return
        }
        // The free name first: the instructions and the mailbox must carry the same one.
        let base = RoomStore.sanitize(agentName.trimmingCharacters(in: .whitespaces).isEmpty ? role.id : agentName)
        let name = RoomStore.uniqueName(project: projectPath, base: base)
        do {
            if let linkedTask {
                guard linkedTask.status == .todo,
                      try store.projectTasks(projectPath).first(where: { $0.id == linkedTask.id }) == linkedTask else {
                    error = "The task changed. Reopen it before launching an agent."
                    return
                }
            }
            var target = projectPath
            if useWorktree {
                target = try GitInspector.addWorktree(repository: projectPath, branch: branch)
            }
            let added = try store.addAgent(project: projectPath, roomID: roomID, role: role, name: name, preset: preset,
                                           model: model, prompt: prompt, worktree: useWorktree, directory: target,
                                           canRun: { store.canLaunch($0, project: projectPath) })
            if var task = linkedTask {
                do {
                    task.agentID = added.id
                    task.roomID = roomID
                    try store.saveProjectTask(task, project: projectPath, creating: false)
                } catch {
                    store.roomError = "Agent launched in \(target), but task assignment failed: \(error.localizedDescription)"
                }
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// What the lead of a room may start by itself: how many agents, which programs and roles.
struct LeadLaunchSheet: View {
    let projectPath: String
    let room: Room
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var policy: LeadLaunchPolicy
    @State private var error: String?

    init(projectPath: String, room: Room) {
        self.projectPath = projectPath
        self.room = room
        _policy = State(initialValue: .load(projectPath, room: room.id))
    }

    var body: some View {
        SheetScaffold(title: "Lead of “\(room.name)”", icon: "star", primaryTitle: "Save",
                      primaryDisabled: policy.isEnabled && (policy.programs.isEmpty || policy.roles?.isEmpty == true),
                      primary: save) {
            SheetToggle("Lead can pause and resume agents", isOn: Binding(
                get: { policy.canPauseAgents == true },
                set: { policy.canPauseAgents = $0 }
            ), help: "The lead can pause work and resume paused agents in this room, including agents you paused.")
            SheetToggle("Lead can launch agents", isOn: $policy.isEnabled,
                        help: "The lead starts closed agents of this room and adds new ones without asking you. Each agent spends your quota.")
            if policy.isEnabled {
                SheetRow("Running agents") {
                    Stepper(value: $policy.maxRunning, in: LeadLaunchPolicy.range) {
                        Text("Up to \(policy.maxRunning), including the lead").monospacedDigit()
                    }
                }
                SheetRow("Agents") {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                        ForEach(LeadLaunchPolicy.programIDs.compactMap(AgentCatalog.preset)) { preset in
                            Toggle(preset.title, isOn: contains(preset.id, in: $policy.programs))
                        }
                        Text("Agents that skip permissions or have full access are launched only by you.")
                            .font(.system(size: DesignTokens.TextSize.metadata))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                SheetRow("Roles") {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                        Toggle("All roles", isOn: Binding(
                            get: { policy.roles == nil },
                            set: { policy.roles = $0 ? nil : Set(store.roles.map(\.id)) }))
                        if policy.roles != nil {
                            ForEach(store.roles) { role in
                                Toggle(role.title, isOn: contains(role.id, in: Binding(
                                    get: { policy.roles ?? [] }, set: { policy.roles = $0 })))
                                    .padding(.leading, DesignTokens.Spacing.md)
                            }
                        }
                    }
                }
            }
            if let error { SheetError(error) }
        }
        .toggleStyle(.checkbox)
    }

    private func contains(_ id: String, in set: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(id) }, set: { isOn in
            if isOn { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) }
        })
    }

    private func save() {
        let previous = LeadLaunchPolicy.load(projectPath, room: room.id)
        do {
            try policy.save(projectPath, room: room.id)
        } catch {
            self.error = error.localizedDescription
            return
        }
        if policy.canPauseAgents == true, previous.canPauseAgents != true {
            store.tellLead(of: room.id, project: projectPath, "You can now use ashterm pause NAME and ashterm resume NAME in this room.")
        }
        if policy.isEnabled, !previous.isEnabled { store.tellLead(of: room.id, project: projectPath, "The user lets you start agents in this room. Details: ashterm launch") }
        dismiss()
    }
}

/// How much of a room fits its card.
enum RoomWidth {
    /// Launch All is an icon, and agents show their status under the name.
    case narrow
    /// Agents show their status under the name.
    case compact
    case full

    init(_ width: CGFloat) {
        self = width < 520 ? .narrow : width < 680 ? .compact : .full
    }
}

/// One agent of the room as in docs/mockups/44-room-launch.html: role tile, name and model, Lead,
/// status, Task, launch or pause, its session, and the rest under the overflow menu.
struct RoomAgentRow: View {
    let agent: RoomAgent
    let projectPath: String
    /// The card is too narrow for the Lead and status columns: they go to the name's column.
    var isCompact = false
    let onDelete: () -> Void
    @Environment(SessionStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLead: Bool { store.rooms[projectPath]?.isLead(agent) == true }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: store.role(id: agent.roleID)?.icon ?? "cpu")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: DesignTokens.Radius.card))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    Text(agent.name)
                        .font(.system(size: DesignTokens.TextSize.emphasizedRow, weight: .semibold))
                        .lineLimit(1)
                    if isCompact && isLead {
                        Image(systemName: "star.fill")
                            .symbolRenderingMode(.multicolor)
                            .accessibilityLabel("Lead")
                            .help("Room lead: talks to other rooms")
                    }
                    if agent.worktree {
                        Image(systemName: "arrow.triangle.branch")
                            .foregroundStyle(.secondary)
                            .help("Works in its own git worktree")
                    }
                }
                Text(detail)
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(detail)
                if isCompact { status.font(.system(size: DesignTokens.TextSize.metadata)) }
            }
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            if !isCompact {
                Group {
                    if isLead {
                        Label("Lead", systemImage: "star.fill")
                            .symbolRenderingMode(.multicolor)
                            .foregroundStyle(.primary)
                            .help("Room lead: talks to other rooms")
                    }
                }
                .frame(width: 70, alignment: .leading)
                status.frame(minWidth: 150, alignment: .leading)
            }
            Button("Task") { store.presentedSheet = .roomTask(projectPath, agent.id) }
                .help("A new task into the agent's session")
            actionButton
            sessionButton
            overflowMenu
        }
        .font(.system(size: DesignTokens.TextSize.body))
    }

    private var status: some View {
        let activity = store.activity(of: agent)
        return StatusLabel(style: DesignTokens.StatusStyle(activity), emphasized: activity == .needsAttention)
    }

    private enum Action { case launch, pause, resume }

    private var pausedWithRoom: Bool { store.rooms[projectPath]?.room(of: agent)?.isPaused == true }

    private var action: Action {
        if store.rooms[projectPath]?.isPaused(agent) == true { return .resume }
        return store.session(for: agent) == nil ? .launch : .pause
    }

    /// Launch, pause or resume: one slot of a fixed size, so rows stay put when the state changes.
    private var actionButton: some View {
        let action = action
        return Group {
            switch action {
            case .launch:
                let problem = store.relaunchProblem(agent, project: projectPath)
                slotButton("Launch \(agent.name)", symbol: "play.fill", color: DesignTokens.Status.working,
                           help: problem ?? InterfaceLanguage.current.text("Launch the agent: new session with the same role, model and room"),
                           isEnabled: problem == nil) {
                    store.relaunch(agent, project: projectPath)
                }
            case .pause:
                slotButton("Pause \(agent.name)", symbol: "pause.fill", color: DesignTokens.textSecondary,
                           help: InterfaceLanguage.current.text("Pause the agent: its processes freeze and no tokens are spent")) {
                    store.setPaused(true, agent: agent, project: projectPath)
                }
            case .resume:
                slotButton("Resume \(agent.name)", symbol: "play.fill", color: DesignTokens.Status.attention,
                           help: pausedWithRoom ? InterfaceLanguage.current.text("The whole room is paused: resume the room first")
                                                : InterfaceLanguage.current.text("Resume the agent"),
                           isEnabled: !pausedWithRoom) {
                    store.setPaused(false, agent: agent, project: projectPath)
                }
            }
        }
        .frame(width: 32, height: 32)
        .animation(DesignTokens.Motion.statusFade(reduceMotion: reduceMotion), value: action)
    }

    private func slotButton(_ title: LocalizedStringKey, symbol: String, color: Color, help: String,
                            isEnabled: Bool = true, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .foregroundStyle(isEnabled ? color : DesignTokens.Status.closed)
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .disabled(!isEnabled)
        .help(help)
    }

    /// Goes to the live session; a closed agent has none to open.
    private var sessionButton: some View {
        let closed = store.session(for: agent) == nil
        return Button("Open Session", systemImage: "apple.terminal") { focus() }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: 32, height: 32)
            .disabled(closed)
            .help(closed ? "The session is closed" : "Go to the agent's session")
    }

    private var overflowMenu: some View {
        let pausedAlone = agent.isPaused == true
        let problem = store.relaunchProblem(agent, project: projectPath)
        let closed = store.session(for: agent) == nil
        return Menu {
            if closed && store.canResume(agent) {
                Button("Resume Conversation", systemImage: "arrow.uturn.backward.circle") {
                    store.relaunch(agent, project: projectPath, resume: true)
                }
                .disabled(problem != nil)
            }
            if agent.fallback != nil {
                Button("Switch Back to \(agent.fallback?.model ?? "Its Own Model")", systemImage: "arrow.uturn.backward") {
                    store.switchBack(agent, project: projectPath)
                }
            }
            if agent.fallback == nil, let cloud = AgentCatalog.cloudCounterpart(of: agent.presetID) {
                Button("Run on \(cloud.toolName) Models", systemImage: "cloud") {
                    store.runOnCloud(agent, project: projectPath)
                }
            }
            Button(pausedAlone ? "Resume" : "Pause", systemImage: pausedAlone ? "play.fill" : "pause.fill") {
                store.setPaused(!pausedAlone, agent: agent, project: projectPath)
            }
            .disabled(pausedWithRoom || (closed && !pausedAlone))
            Button("Appoint as Lead", systemImage: "star") { store.appoint(agent, project: projectPath) }
                .disabled(isLead)
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive, action: onDelete)
        } label: {
            Label("Agent Actions", systemImage: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .labelStyle(.iconOnly)
        .fixedSize()
        .frame(width: 32, height: 32)
        .help(pausedWithRoom ? "The whole room is paused. Resume the conversation, appoint as lead, or delete the agent"
                             : "Resume the conversation, pause, appoint as lead, or delete the agent")
    }

    private var detail: String {
        var parts = [store.role(id: agent.roleID)?.title ?? agent.roleID]
        if agent.fallback != nil { parts.append("local fallback") }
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

    /// docs/mockups/11-task.png
    var body: some View {
        SheetScaffold(title: "Task for \(agent?.name ?? "agent")", icon: "text.badge.plus",
                      primaryTitle: session == nil ? "Start and send" : "Send",
                      primaryDisabled: !canSend || task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      primary: send) {
            if let agent {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    Text(path(for: agent))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    RoomStatusBadge(activity: store.activity(of: agent))
                }
            }
            TextField("Task", text: $task,
                      prompt: Text("For example: add tests for the /users API and fix what fails"),
                      axis: .vertical)
                .labelsHidden()
                .lineLimit(3...8)
                .controlSize(.large)
            if let session {
                if session.summary.jobs.isEmpty {
                    Label("The agent in this session has already exited: the text would go to the shell. Open the session and restart the agent.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DesignTokens.Status.attention)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if let agent {
                if let problem = store.relaunchProblem(agent, project: projectPath) {
                    SheetError("The agent's session is closed and cannot be started. \(problem).")
                } else {
                    Label("The agent's session is closed: a new one starts with the same role and gets this task.",
                          systemImage: "arrow.clockwise.circle")
                        .fixedSize(horizontal: false, vertical: true)
                    if store.canResume(agent) {
                        SheetToggle("Continue the agent's last conversation", isOn: $resume)
                    }
                }
            }
            Text(session == nil ? "The task becomes the agent's first prompt." : "This message goes directly to the agent's terminal.")
                .font(.system(size: DesignTokens.TextSize.metadata))
                .foregroundStyle(.secondary)
        }
    }

    /// `ashTerm / Main / Frontend`.
    private func path(for agent: RoomAgent) -> String {
        let room = store.rooms[projectPath]?.room(of: agent)?.name
        return [URL(fileURLWithPath: projectPath).lastPathComponent, room, agent.name]
            .compactMap(\.self).joined(separator: " / ")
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

// MARK: ProjectMemory begin (storage is self-contained: Tests/Standalone/ProjectMemoryTests.swift compiles this block alone)

/// What the team has settled on for a project: decisions, requirements, problems and results.
/// Kept outside the project, in Application Support/ashTerm/project-memory/<SHA256 of the project path>/,
/// so private notes can never be committed. The file is replaced atomically under a file lock.
/// An entry reaches agents (`context`) only after the user marks it as shared.
/// Every call takes the storage `root`, so tests can use a temporary one.
struct ProjectMemory {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case decision, requirement, problem, result
        var id: String { rawValue }
        var title: String {
            switch self {
            case .decision: "Decision"
            case .requirement: "Requirement"
            case .problem: "Problem"
            case .result: "Result"
            }
        }
    }

    struct Entry: Codable, Identifiable, Equatable {
        let id: String
        var kind: Kind
        var text: String
        let createdAt: Date
        var updatedAt: Date
        /// Whether the entry goes into the shared context. New entries stay private.
        var isShared: Bool
        /// The agent that suggested the entry; nil for the user's own.
        var author: String?
    }

    /// Longest text of one entry.
    static let maxEntryLength = 2000
    /// Longest shared context handed to agents.
    static let contextLimit = 2000

    enum Failure: Error, LocalizedError {
        case emptyText
        case missing
        case unreadable

        var errorDescription: String? {
            switch self {
            case .emptyText: "The entry is empty."
            case .missing: "The entry no longer exists."
            case .unreadable: "The project memory file cannot be read; it was left untouched."
            }
        }
    }

    // MARK: Storage

    /// Application Support/ashTerm/project-memory
    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ashTerm", isDirectory: true)
            .appendingPathComponent("project-memory", isDirectory: true)
    }

    /// One folder per project, named by the SHA-256 of the project's standardized path.
    static func directory(for project: String, root: URL = defaultRoot) -> URL {
        let path = URL(fileURLWithPath: project).standardizedFileURL.path
        let name = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(name, isDirectory: true)
    }

    static func url(for project: String, root: URL = defaultRoot) -> URL {
        directory(for: project, root: root).appendingPathComponent("memory.json")
    }

    /// Entries oldest first. A missing file is an empty memory; a damaged one throws, so it is never overwritten.
    static func load(project: String, root: URL = defaultRoot) throws -> [Entry] {
        let url = url(for: project, root: root)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let data = try? Data(contentsOf: url),
              let entries = try? decoder.decode([Entry].self, from: data) else { throw Failure.unreadable }
        return entries
    }

    @discardableResult
    static func add(project: String, root: URL = defaultRoot, kind: Kind, text: String,
                    author: String? = nil, shared: Bool = false, now: Date = Date()) throws -> Entry {
        let text = try clean(text)
        let entry = Entry(id: UUID().uuidString, kind: kind, text: text, createdAt: now, updatedAt: now, isShared: shared,
                          author: author)
        try change(project: project, root: root) { $0.append(entry) }
        return entry
    }

    static func edit(project: String, root: URL = defaultRoot, id: String, kind: Kind? = nil, text: String? = nil,
                     shared: Bool? = nil, now: Date = Date()) throws {
        let text = try text.map(clean)
        try change(project: project, root: root) { entries in
            guard let index = entries.firstIndex(where: { $0.id == id }) else { throw Failure.missing }
            if let kind { entries[index].kind = kind }
            if let text { entries[index].text = text }
            if let shared { entries[index].isShared = shared }
            entries[index].updatedAt = now
        }
    }

    static func remove(project: String, root: URL = defaultRoot, id: String) throws {
        try change(project: project, root: root) { entries in
            guard entries.contains(where: { $0.id == id }) else { throw Failure.missing }
            entries.removeAll { $0.id == id }
        }
    }

    // MARK: Shared context

    /// The entries the user chose to share, newest first, as plain text of at most `contextLimit`
    /// characters. Empty when nothing is shared or the memory cannot be read.
    static func context(project: String, root: URL = defaultRoot) -> String {
        guard let entries = try? load(project: project, root: root) else { return "" }
        return context(of: entries)
    }

    /// How much of the limit the shared entries need. Past the limit, some do not reach the agents.
    static func contextSize(of entries: [Entry]) -> Int { context(of: entries, limit: .max).count }

    static func context(of entries: [Entry], limit: Int = contextLimit) -> String {
        let header = "Project memory:"
        let lines = entries.filter(\.isShared).sorted(by: { $0.updatedAt > $1.updatedAt }).map { entry in
            "\n- \(entry.kind.title): " + entry.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        var text = header
        // An entry that does not fit is skipped, so it cannot push out shorter ones.
        for line in lines where text.count + line.count <= limit { text += line }
        if text == header, let first = lines.first {
            // Nothing fits whole: keep the beginning of the newest entry rather than nothing.
            text += String(first.prefix(max(limit - header.count - 1, 0))) + "…"
        }
        return text == header ? "" : String(text.prefix(limit))
    }

    // MARK: Internals

    private static func clean(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.emptyText }
        return String(trimmed.prefix(maxEntryLength))
    }

    /// Reads, changes and writes under an exclusive lock, so two processes cannot lose each other's changes.
    private static func change(project: String, root: URL, _ body: (inout [Entry]) throws -> Void) throws {
        let directory = directory(for: project, root: root)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let lock = open(directory.appendingPathComponent("memory.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { flock(lock, LOCK_UN) }
        var entries = try load(project: project, root: root)
        try body(&entries)
        try encoder.encode(entries).write(to: url(for: project, root: root), options: .atomic)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

// MARK: ProjectMemory end

/// The Memory tab of the dashboard: the project's decisions, requirements, problems and results.
struct ProjectMemoryView: View {
    let project: String
    @State private var entries: [ProjectMemory.Entry] = []
    @State private var filter: ProjectMemory.Kind?
    @State private var newKind = ProjectMemory.Kind.decision
    @State private var draft = ""
    @State private var editingID: String?
    @State private var editText = ""
    @State private var error: String?
    @State private var showsHelp = false

    private var shown: [ProjectMemory.Entry] {
        entries.filter { filter == nil || $0.kind == filter }.sorted { $0.updatedAt > $1.updatedAt }
    }

    private var sharedCount: Int { entries.filter(\.isShared).count }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $filter) {
                    Text("All").tag(ProjectMemory.Kind?.none)
                    ForEach(ProjectMemory.Kind.allCases) { Text(LocalizedStringKey($0.title + "s")).tag(ProjectMemory.Kind?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Button("About project memory", systemImage: "questionmark.circle") { showsHelp = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("About project memory")
                    .popover(isPresented: $showsHelp, arrowEdge: .bottom) { help }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.bottom, 6)
            }
            if shown.isEmpty {
                ContentUnavailableView {
                    Label("No memory yet", systemImage: "brain")
                } description: {
                    Text("Write down decisions, requirements, problems and results. Only entries you share reach the agents.")
                } actions: {
                    examples
                }
                    .frame(maxHeight: .infinity)
            } else {
                List(shown) { row($0) }
            }
            Divider()
            composer
        }
        .task {
            // Agents add suggestions while the page is open.
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var examples: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
            example(.decision, "Use SQLite: the app has to work offline.")
            example(.requirement, "Support macOS 15 and later.")
            example(.problem, "The export test fails now and then on slow machines.")
            example(.result, "Search is four times faster after the new index.")
        }
        .font(.callout)
        .frame(maxWidth: 460)
        .padding(.top, 12)
    }

    private func example(_ kind: ProjectMemory.Kind, _ text: LocalizedStringKey) -> some View {
        GridRow {
            Text(LocalizedStringKey(kind.title)).foregroundStyle(.secondary)
            Text(text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("About project memory").font(.headline)
            Text("New entries are private, including those agents suggest. Click the circle next to an entry to share it with every agent of the project, and again to make it private.")
            Text("Agents get up to \(ProjectMemory.contextLimit) characters, the most recently changed entries first. Entries that do not fit are left out.")
            Text("Do not share passwords or keys: shared entries are sent to the agents' model providers.")
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 320, alignment: .leading)
        .padding()
    }

    private func row(_ entry: ProjectMemory.Entry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                run { try ProjectMemory.edit(project: project, id: entry.id, shared: !entry.isShared) }
            } label: {
                Image(systemName: entry.isShared ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(entry.isShared ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(entry.isShared ? "Shared with agents: click to keep private" : "Private: click to share with agents")
            .accessibilityLabel(entry.isShared ? "Shared with agents" : "Private")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(LocalizedStringKey(entry.kind.title))
                    Text(verbatim: "· \(entry.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    if let author = entry.author { Text("· suggested by \(author)") }
                }
                .font(.caption).foregroundStyle(.secondary)
                if editingID == entry.id {
                    TextField("Text", text: $editText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...6)
                        .onSubmit { saveEdit(entry) }
                    HStack {
                        Button("Save") { saveEdit(entry) }.disabled(editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Cancel") { editingID = nil }
                    }
                    .controlSize(.small)
                } else {
                    Text(entry.text).textSelection(.enabled)
                }
            }
        }
        .contextMenu {
            Button("Edit") { editingID = entry.id; editText = entry.text }
            Menu("Change Type") {
                ForEach(ProjectMemory.Kind.allCases) { kind in
                    Button(LocalizedStringKey(kind.title)) { run { try ProjectMemory.edit(project: project, id: entry.id, kind: kind) } }
                }
            }
            Button("Delete", role: .destructive) { run { try ProjectMemory.remove(project: project, id: entry.id) } }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                Picker("Type", selection: $newKind) {
                    ForEach(ProjectMemory.Kind.allCases) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                .labelsHidden().fixedSize()
                TextField("Add to the project memory…", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...6)
                    .onSubmit(add)
                Button("Add", systemImage: "plus", action: add)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            usage
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// Orange from 80% of the context, red once entries are left out.
    @ViewBuilder private var usage: some View {
        let size = ProjectMemory.contextSize(of: entries), limit = ProjectMemory.contextLimit
        let nearLimit = size * 5 >= limit * 4
        VStack(alignment: .leading, spacing: 2) {
            Text("\(sharedCount) of \(entries.count) shared with agents · \(size) of \(limit) characters of context")
            if size > limit {
                Label("Not everything fits: some shared entries do not reach the agents. Shorten them or make some private.",
                      systemImage: "exclamationmark.triangle.fill")
            } else if nearLimit {
                Label("Almost at the limit: entries that do not fit will not reach the agents.",
                      systemImage: "exclamationmark.triangle")
            }
        }
        .font(.caption)
        .foregroundStyle(size > limit ? AnyShapeStyle(.red) : nearLimit ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
    }

    private func add() {
        run { try ProjectMemory.add(project: project, kind: newKind, text: draft) }
        if error == nil { draft = "" }
    }

    private func saveEdit(_ entry: ProjectMemory.Entry) {
        run { try ProjectMemory.edit(project: project, id: entry.id, text: editText) }
        if error == nil { editingID = nil }
    }

    /// Runs a change, then shows what is on disk now; a failure is shown, never swallowed.
    private func run(_ change: () throws -> Void) {
        do {
            try change()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        reload()
    }

    private func reload() {
        do { entries = try ProjectMemory.load(project: project) } catch { self.error = error.localizedDescription }
    }
}
