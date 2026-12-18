import AppKit
import AshCore
import AVFoundation
import Speech
import SwiftUI
import UniformTypeIdentifiers

extension SessionStore {
    /// Asks for a folder that already exists and lists it next to the projects folder's own.
    func chooseExistingProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = InterfaceLanguage.current.text("Choose a project folder. It stays where it is; nothing is moved or copied.")
        panel.prompt = InterfaceLanguage.current.text("Add")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try addExternalProject(url.path)
            // The added project must be in sight: not folded away, not filtered out.
            UserDefaults.standard.set(true, forKey: "projectsSectionExpanded")
            historySearch = ""
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = InterfaceLanguage.current.text("Could not add “\(url.lastPathComponent)”")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

/// Sidebar section with the projects of the projects folder, grouped as on disk, and the added folders.
struct ProjectsSection: View {
    @Environment(SessionStore.self) private var store
    @AppStorage("projectsSectionExpanded") private var isExpanded = true

    var body: some View {
        let nodes = filtered(store.projects, by: store.historySearch)
        let query = store.historySearch.trimmingCharacters(in: .whitespaces)
        let unavailable = store.unavailableProjectPaths.filter {
            query.isEmpty || $0.localizedCaseInsensitiveContains(query)
        }
        // Two projects of the same name are told apart by where they are.
        let names = store.projects.flatMap(\.projectTree).map(\.name)
        let repeated = Set(Dictionary(grouping: names, by: \.self).filter { $0.value.count > 1 }.keys)
        Section(isExpanded: $isExpanded) {
            ForEach(nodes) { node in
                ProjectTreeRow(node: node, repeatedNames: repeated)
            }
            ForEach(unavailable, id: \.self) { path in
                UnavailableProjectRow(path: path)
            }
            if nodes.isEmpty && unavailable.isEmpty {
                // docs/mockups/28-search.png, kept in the sidebar so the open session stays in view.
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text(query.isEmpty ? "No projects yet" : "No matching projects").fontWeight(.medium)
                    Text(query.isEmpty ? "Create a project or add a folder you already have."
                         : "Try a different name or clear your search.")
                        .font(.system(size: DesignTokens.TextSize.metadata))
                        .foregroundStyle(.secondary)
                    if query.isEmpty {
                        Button("Add Existing Folder…") { store.chooseExistingProject() }
                            .buttonStyle(.link)
                    } else {
                        Button("Clear search") { store.historySearch = "" }
                            .buttonStyle(.link)
                    }
                }
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .selectionDisabled()
            }
        } header: {
            let count = store.projects.reduce(0) { $0 + $1.projectCount }
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text("Projects")
                    .help(Format.count(count, "project", "projects"))
                Spacer()
                Menu {
                    Button("New Project…") { store.presentedSheet = .newProject }
                    Button("Add Existing Folder…") { store.chooseExistingProject() }
                } label: {
                    Label("Add Project", systemImage: "folder.badge.plus")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 24, minHeight: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("New project or existing folder")
            }
            .contextMenu {
                Button("Refresh Projects") { store.reloadProjects() }
            }
        }
    }

    /// Keeps projects whose name or path matches, and the groups leading to them.
    private func filtered(_ nodes: [ProjectNode], by search: String) -> [ProjectNode] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return nodes }
        return nodes.compactMap { node in
            switch node.kind {
            case .project:
                return node.name.localizedCaseInsensitiveContains(query) || node.path.localizedCaseInsensitiveContains(query)
                    ? node : nil
            case .group:
                let children = filtered(node.children, by: query)
                return children.isEmpty ? nil
                    : ProjectNode(name: node.name, path: node.path, kind: .group, children: children, lastClaudeUse: nil)
            }
        }
    }
}

/// An added folder that cannot be read right now: moved, deleted or on a disconnected disk.
private struct UnavailableProjectRow: View {
    let path: String
    @Environment(SessionStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(DesignTokens.danger)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text(URL(fileURLWithPath: path).lastPathComponent)
                    .font(.system(size: DesignTokens.TextSize.body, weight: .semibold))
                    .lineLimit(1)
                Text("Folder unavailable")
                    .font(.system(size: DesignTokens.TextSize.metadata))
                Text(Format.abbreviatePath(path))
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(path)
                HStack(spacing: DesignTokens.Spacing.sm) {
                    Button("Retry") { store.reloadProjects() }
                    Button("Remove from ashTerm") { store.removeExternalProject(path) }
                        .help("Files on disk are kept")
                }
                .buttonStyle(.borderless)
                .controlSize(.regular)
                .frame(minHeight: 24)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .selectionDisabled()
        .contextMenu {
            Button("Retry") { store.reloadProjects() }
            RemoveProjectButton(path: path)
        }
    }
}

private struct RemoveProjectButton: View {
    let path: String
    @Environment(SessionStore.self) private var store

    var body: some View {
        Section("Files on disk are kept") {
            Button("Remove from ashTerm") { store.removeExternalProject(path) }
        }
    }
}

private struct ProjectTreeRow: View {
    let node: ProjectNode
    var repeatedNames: Set<String> = []
    @Environment(SessionStore.self) private var store
    @State private var isExpanded = false

    var body: some View {
        switch node.kind {
        case .group:
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(node.children) { ProjectTreeRow(node: $0, repeatedNames: repeatedNames) }
            } label: {
                // A folder of projects is a header, not a destination (SPEC-2.0-additions, Sidebar).
                HStack {
                    Text(node.name)
                        .font(.system(size: DesignTokens.TextSize.metadata, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text(String(node.projectCount))
                        .font(.system(size: DesignTokens.TextSize.metadata))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .help(Format.count(node.projectCount, "project", "projects"))
                }
                .selectionDisabled()
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(node.name), \(Format.count(node.projectCount, "project", "projects"))")
                .contextMenu { groupMenu }
            }
        case .project(let markers):
            let room = store.rooms[node.path]
            let working = room?.agents.contains { store.activity(of: $0) == .working } ?? false
            let label = ProjectLabel(node: node, markers: markers, isOpen: store.hasOpenSession(in: node.path),
                                     isWorking: working, roomCount: room?.agents.count ?? 0,
                                     showsLocation: repeatedNames.contains(node.name))
                .help(ProjectLabel.help(node: node, markers: markers, roomCount: room?.agents.count ?? 0))
                .contextMenu { projectMenu }
                .tag(node.path)
            if let room, !room.agents.isEmpty {
                DisclosureGroup(isExpanded: $isExpanded) {
                    ForEach(room.rooms) { group in
                        RoomHeaderRow(name: group.name, agentCount: room.agents(in: group.id).count)
                        ForEach(room.agents(in: group.id)) { agent in
                            RoomAgentSidebarRow(agent: agent, projectPath: node.path)
                        }
                    }
                } label: {
                    label
                }
            } else {
                label
            }
        }
    }

    @ViewBuilder
    private var projectMenu: some View {
        Button("Launch Claude Code") { store.quickLaunch(AgentCatalog.defaultPreset, in: node.path) }
        if let resume = AgentCatalog.preset(id: "claude-continue") {
            Button("Continue Last Conversation") { store.quickLaunch(resume, in: node.path) }
                .disabled(!node.markers.contains(.claudeHistory))
        }
        Menu("Launch Agent") {
            AgentPresetMenuItems { store.quickLaunch($0, in: node.path) }
        }
        if !store.closedAgents(node.path).isEmpty {
            Button("Launch all agents") { store.relaunchAll(in: node.path) }
                .help("Start every closed agent of the project, each on its own role and model")
        }
        Button("Add Agent…") { store.presentedSheet = .addAgent(node.path) }
        Button("Open a Session in the Folder") { store.newSession(in: node.path) }
        Button("Add Service…") { ServicePrompt.run(in: node.path) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(node.path, forType: .string)
        }
        Button("Refresh Projects") { store.reloadProjects() }
        let addedPath = ExternalProject.resolve(node.path)
        if store.externalProjectPaths.contains(addedPath) {
            Divider()
            RemoveProjectButton(path: addedPath)
        }
    }

    @ViewBuilder
    private var groupMenu: some View {
        Button("New Project Here…") { store.newProject(in: node.path) }
        Button("Open a Session in the Folder") { store.newSession(in: node.path) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }
        let addedPath = ExternalProject.resolve(node.path)
        if store.externalProjectPaths.contains(addedPath) {
            Divider()
            RemoveProjectButton(path: addedPath)
        }
    }
}

/// A room's name over its agents, as in docs/mockups/31-session.png.
private struct RoomHeaderRow: View {
    let name: String
    let agentCount: Int

    var body: some View {
        HStack {
            Text(name)
                .font(.system(size: DesignTokens.TextSize.metadata, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "person.2")
                .font(.system(size: DesignTokens.TextSize.caption))
                .foregroundStyle(.secondary)
        }
        .selectionDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Room \(name), \(agentCount) agents")
    }
}

/// The role's symbol on a quiet rounded square: the leading mark of an agent row.
struct RoleTile: View {
    let symbol: String
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .background(Color.primary.opacity(0.08), in: .rect(cornerRadius: DesignTokens.Radius.badge + 1))
            .accessibilityHidden(true)
    }
}

/// One agent of the project room under the project row: status and quick controls.
private struct RoomAgentSidebarRow: View {
    let agent: RoomAgent
    let projectPath: String
    @Environment(SessionStore.self) private var store

    var body: some View {
        let session = store.session(for: agent)
        let problem = session == nil ? store.relaunchProblem(agent, project: projectPath) : nil
        Button {
            if let session {
                store.sidebarSelection = session.id
            } else if problem == nil {
                store.relaunch(agent, project: projectPath)
            }
        } label: {
            let activity = store.activity(of: agent)
            HStack(spacing: DesignTokens.Spacing.sm) {
                RoleTile(symbol: store.role(id: agent.roleID)?.icon ?? "cpu")
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.name)
                        .font(.system(size: DesignTokens.TextSize.control, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    StatusLabel(style: DesignTokens.StatusStyle(activity), emphasized: activity == .needsAttention)
                        .font(.system(size: DesignTokens.TextSize.caption))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: DesignTokens.Spacing.sidebarRowWithSubtitle - DesignTokens.Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(agent.name) · \(subtitle)\n"
              + (session != nil ? "Show the agent's session"
                 : problem.map { "The agent's session is closed. \($0)." }
                 ?? "The agent's session is closed: click to start a new session with the same role"))
        .accessibilityElement(children: .combine)
        .contextMenu { agentMenu }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let task = agent.task, !task.isEmpty { parts.append(task) }
        if agent.fallback != nil { parts.append("local fallback") }
        if let model = agent.model, !model.isEmpty { parts.append(model) }
        if parts.isEmpty { parts.append(store.role(id: agent.roleID)?.title ?? agent.roleID) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var agentMenu: some View {
        Button("Show Session") {
            if let session = store.session(for: agent) { store.sidebarSelection = session.id }
        }
        .disabled(store.session(for: agent) == nil)
        if store.session(for: agent) == nil {
            let problem = store.relaunchProblem(agent, project: projectPath)
            Button("Start New Session") { store.relaunch(agent, project: projectPath) }
                .disabled(problem != nil)
            Button("Resume Conversation") { store.relaunch(agent, project: projectPath, resume: true) }
                .disabled(problem != nil || !store.canResume(agent))
        }
        Button("Task…") { store.presentedSheet = .roomTask(projectPath, agent.id) }
        if agent.fallback != nil {
            Button("Switch Back from Local Model") { store.switchBack(agent, project: projectPath) }
        }
        if agent.fallback == nil, let cloud = AgentCatalog.cloudCounterpart(of: agent.presetID) {
            Button("Run on \(cloud.toolName) Models") {
                store.runOnCloud(agent, project: projectPath)
            }
        }
        Divider()
        Button("Room Folder in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([RoomStore.directory(for: projectPath)])
        }
        Button("Remove from Room", role: .destructive) {
            try? RoomStore.removeAgent(project: projectPath, id: agent.id)
            store.reloadProjects()
        }
    }
}

/// One line per project, as in docs/mockups/31-session.png: folder, name and an activity glyph.
/// Markers, last Claude use and the room size go to the help tag to keep the list calm.
private struct ProjectLabel: View {
    let node: ProjectNode
    let markers: ProjectMarkers
    let isOpen: Bool
    /// An agent of the project room is working right now.
    var isWorking = false
    /// Agents living in the project room, 0 when there is no room.
    let roomCount: Int
    var showsLocation = false

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(node.name)
                    .font(.system(size: DesignTokens.TextSize.body, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if showsLocation {
                    let parent = URL(fileURLWithPath: node.path).deletingLastPathComponent().path
                    Text(Format.abbreviatePath(parent))
                        .font(.system(size: DesignTokens.TextSize.metadata))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            // A glyph, not a colour-only dot (SPEC-2.0-additions, Sidebar).
            if isWorking {
                Image(systemName: DesignTokens.StatusStyle.working.symbol)
                    .font(.system(size: DesignTokens.TextSize.caption))
                    .foregroundStyle(DesignTokens.Status.working)
                    .help("Working")
                    .accessibilityLabel("Working")
            } else if isOpen {
                Image(systemName: "apple.terminal")
                    .font(.system(size: DesignTokens.TextSize.caption))
                    .foregroundStyle(.secondary)
                    .help("A session is open")
                    .accessibilityLabel("A session is open")
            }
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Path, then `Claude 2 days ago · git`, the room size and the open session, one per line.
    static func help(node: ProjectNode, markers: ProjectMarkers, roomCount: Int) -> String {
        var lines = [node.path]
        let details = details(node: node, markers: markers)
        if !details.isEmpty { lines.append(details) }
        if roomCount > 0 { lines.append(Format.count(roomCount, "agent", "agents") + " in the room") }
        lines.append("Click to open the project overview")
        return lines.joined(separator: "\n")
    }

    static func details(node: ProjectNode, markers: ProjectMarkers) -> String {
        var parts: [String] = []
        if let used = node.lastClaudeUse {
            parts.append("Claude " + Format.relative(used))
        } else if markers.contains(.claudeMD) {
            parts.append("CLAUDE.md")
        } else if markers.contains(.claudeSettings) {
            parts.append(".claude")
        }
        if markers.contains(.otherAgents) { parts.append("AGENTS.md") }
        if markers.contains(.git) { parts.append("git") }
        if parts.isEmpty, markers.contains(.manifest) { parts.append("project") }
        return parts.joined(separator: " · ")
    }
}

/// A single snapshot of disk-backed data. Session activity and approvals stay live.
private struct MissionProject: Identifiable, Sendable {
    let id: String
    let name: String
    let tasks: [ProjectTask]
    let taskError: String?
    let spend: ProjectSpend
    let budget: Double?
    let status: String?

    var overBudget: Bool { budget.map { $0 > 0 && spend.apiUSD >= $0 } ?? false }
    var blocked: [ProjectTask] { tasks.filter { $0.status == .blocked } }

    /// Silence is a reason to check, never a reason to stop a process.
    func quietTasks(lastActivity: [String: Date], now: Date = Date()) -> [ProjectTask] {
        tasks.filter { task in
            guard task.status == .inProgress, let id = task.agentID, let last = lastActivity[id] else { return false }
            return now.timeIntervalSince(max(last, task.updatedAt)) >= 600
        }
    }

    func unattended(roster: Roster, running: Set<String>) -> [ProjectTask] {
        let connected = Set(roster.agents.compactMap { agent -> String? in
            guard let session = agent.sessionID, running.contains(session) else { return nil }
            return agent.id
        })
        return tasks.filter { task in
            task.status == .inProgress && !connected.contains(task.agentID ?? "")
        }
    }

    init(node: ProjectNode, roster: Roster, history: ProjectSpend.History, since start: Date) {
        id = node.path
        name = node.name
        let state = ProjectState.load(project: node.path)
        budget = state.monthlyBudgetUSD
        status = state.note?.text
        let directories = [node.path] + roster.agents.map(\.directory)
        spend = history.spend(directories: directories, since: start)
        do {
            tasks = try ProjectTaskStore.load(project: node.path).map { $0.normalized(in: roster) }
            taskError = nil
        } catch {
            tasks = []
            taskError = error.localizedDescription
        }
    }
}

private extension MissionProject {
    @MainActor func quietTasks(in store: SessionStore) -> [ProjectTask] {
        guard let roster = store.rooms[id] else { return [] }
        var activity: [String: Date] = [:]
        for agent in roster.agents where !roster.isPaused(agent) {
            guard let session = store.session(for: agent), session.isRunning, !session.isFrozen,
                  store.activity(of: agent) != .needsAttention else { continue }
            activity[agent.id] = max(session.terminalView.lastInputAt, session.terminalView.lastOutputAt)
        }
        return quietTasks(lastActivity: activity)
    }
}

struct MissionControl: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var projects: [MissionProject]?
    @State private var attentionOnly = false
    @State private var search = ""

    private var visible: [MissionProject] {
        let running = Set(store.sessions.filter(\.isRunning).map(\.id))
        return (projects ?? []).filter { project in
            guard search.isEmpty || project.id.localizedCaseInsensitiveContains(search) else { return false }
            guard attentionOnly else { return true }
            return project.overBudget || project.taskError != nil ||
                !project.blocked.isEmpty || !store.approvals(in: project.id).isEmpty ||
                !project.unattended(roster: store.rooms[project.id] ?? Roster(), running: running).isEmpty
                || !project.quietTasks(in: store).isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Mission Control").font(.title2.bold())
                Spacer()
                Toggle("Needs attention", isOn: $attentionOnly).toggleStyle(.button)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Filter projects by name or path", text: $search)
            if projects == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                ContentUnavailableView("No matching projects", systemImage: "folder")
            } else {
                List(visible) { project in
                    MissionProjectRow(project: project)
                }
                .listStyle(.inset)
            }
            Text("Budgets count API cost only; subscription usage is shown in tokens. Open a project to adjust its budget or pause agents.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(minWidth: 650, idealWidth: 760, minHeight: 460, idealHeight: 560)
        .task(id: store.taskRevision) {
            while !Task.isCancelled {
                let nodes = store.projects.flatMap(\.projectTree)
                let rooms = store.rooms
                let records = await store.agentUsage()
                let start = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
                let snapshot = await Task.detached(priority: .utility) {
                    let history = ProjectSpend.History(records)
                    return nodes.map { MissionProject(node: $0, roster: rooms[$0.path] ?? Roster(), history: history, since: start) }
                }.value
                guard !Task.isCancelled else { return }
                projects = snapshot
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
}

private struct MissionProjectRow: View {
    let project: MissionProject
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let roster = store.rooms[project.id] ?? Roster()
        let agents = roster.agents
        let running = Set(store.sessions.filter(\.isRunning).map(\.id))
        let unattended = project.unattended(roster: roster, running: running)
        let quiet = project.quietTasks(in: store)
        let working = agents.filter { store.activity(of: $0) == .working }
        let approvals = store.approvals(in: project.id).count
        let done = project.tasks.filter { $0.status == .done }.count
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(project.name).font(.headline)
                Spacer()
                let limit = project.budget.map { " / " + Format.dollars($0) + " API budget" } ?? ""
                let used = SpendText.summary(apiUSD: project.spend.apiUSD, subscriptionTokens: project.spend.subscriptionTokens)
                    ?? (project.spend.tokens > 0 ? Format.tokens(project.spend.tokens) + " tok" : "No usage reported")
                Text(used + limit)
                    .monospacedDigit().foregroundStyle(project.overBudget ? Color.red : Color.primary)
                Button("Open") {
                    store.sidebarSelection = project.id
                    dismiss()
                }
            }
            Text(Format.abbreviatePath(project.id)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 12) {
                Label("\(working.count) of \(agents.count) working", systemImage: "person.2")
                    .help(working.map(\.name).joined(separator: ", "))
                if project.taskError == nil {
                    Label("\(done) of \(project.tasks.count) done", systemImage: "checklist")
                }
                if approvals > 0 {
                    Label("\(approvals) waiting", systemImage: "bell.badge").foregroundStyle(.orange)
                }
                if project.overBudget {
                    Label("Budget reached", systemImage: "gauge.high").foregroundStyle(.red)
                }
            }
            if let error = project.taskError {
                Text("Could not load tasks: \(error)").foregroundStyle(.red)
            }
            if let first = unattended.first {
                Label("In progress without a live session (\(unattended.count)) · \(first.title)",
                      systemImage: "person.crop.circle.badge.exclamationmark")
                    .foregroundStyle(.orange).lineLimit(1)
                    .help(unattended.map(\.title).joined(separator: "\n"))
            }
            if let first = quiet.first {
                Label("No terminal activity for 10+ min (\(quiet.count)) · \(first.title)", systemImage: "clock")
                    .foregroundStyle(.orange).lineLimit(1)
                    .help(quiet.map(\.title).joined(separator: "\n"))
            }
            if !agents.isEmpty {
                DisclosureGroup("Agent assignments") {
                    ForEach(agents) { agent in
                        let tasks = project.tasks.filter { $0.agentID == agent.id && $0.status != .done }
                        HStack {
                            Text(agent.name).fontWeight(.medium)
                            Text(agent.model ?? agent.presetID).foregroundStyle(.secondary)
                            Spacer()
                            Text(tasks.first(where: { $0.status == .inProgress })?.title ?? tasks.first?.title ?? "No open tasks")
                                .lineLimit(1)
                                .help(tasks.map(\.title).joined(separator: "\n"))
                        }
                    }
                }
            }
            ForEach(project.blocked.prefix(3)) { task in
                Label("Blocked · \(task.title)", systemImage: "exclamationmark.octagon")
                    .foregroundStyle(.orange).lineLimit(1)
            }
            if project.blocked.count > 3 {
                Text("+ \(project.blocked.count - 3) more blocked").foregroundStyle(.secondary)
            }
            if let status = project.status {
                Text(status).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 7)
    }
}

// MARK: - Voice tasks

/// Turns a voice recording into a task draft: the recording is picked from a file and
/// transcribed on this Mac, then handed to `onDraft` for editing. Nothing is saved here.
struct VoiceTaskButton: View {
    let project: String
    let roster: Roster
    let onDraft: (ProjectTask) -> Void

    @State private var language = VoiceTaskLanguage.current
    @State private var choosingFile = false
    @State private var progress: VoiceTaskProgress?
    @State private var job: Task<Void, Never>?
    @State private var failure: String?

    var body: some View {
        HStack(spacing: 6) {
            if let progress {
                ProgressView(value: progress.fraction) {
                    Text(progress.label).font(.caption)
                }
                .frame(width: 140)
                Button("Cancel", systemImage: "xmark.circle") { job?.cancel() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Stop transcribing")
            } else {
                Menu {
                    ForEach(VoiceTaskLanguage.allCases) { option in
                        Button(option.title) {
                            language = option
                            choosingFile = true
                        }
                    }
                } label: {
                    Label("Task from Recording", systemImage: "waveform")
                }
                .help("Transcribe a voice recording on this Mac into a task draft")
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): transcribe(url)
            case .failure(let error): failure = error.localizedDescription
            }
        }
        .alert("Could Not Make a Task from the Recording", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .onDisappear { job?.cancel() }
    }

    private func transcribe(_ url: URL) {
        job?.cancel()
        progress = .preparing
        let locale = language.locale
        let names = roster.agents.map(\.name)
        let roster = roster
        job = Task {
            defer { progress = nil; job = nil }
            do {
                let text = try await VoiceTranscription.transcribe(url: url, locale: locale) { update in
                    Task { @MainActor in if progress != nil { progress = update } }
                }
                let draft = try VoiceTaskDraft.make(from: text, agentNames: names,
                                                    maxTitle: ProjectTaskStore.maxTitleLength,
                                                    maxDescription: ProjectTaskStore.maxDescriptionLength)
                let agent = draft.agentName.flatMap { name in roster.agents.first { $0.name == name } }
                onDraft(ProjectTask(title: draft.title, description: draft.description,
                                    roomID: agent.flatMap { roster.roomID(of: $0) }, agentID: agent?.id))
            } catch is CancellationError {
                // Stopped by the user: nothing to report.
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// The language a recording is in.
enum VoiceTaskLanguage: String, CaseIterable, Identifiable {
    case current, english, russian

    var id: String { rawValue }

    var title: String {
        switch self {
        case .current: "Current Language"
        case .english: "English"
        case .russian: "Russian"
        }
    }

    var locale: Locale {
        switch self {
        case .current: .current
        case .english: Locale(identifier: "en-US")
        case .russian: Locale(identifier: "ru-RU")
        }
    }
}

/// How far a transcription has got.
enum VoiceTaskProgress: Equatable, Sendable {
    case preparing
    case downloading(Double)
    case transcribing(Double)

    var fraction: Double? {
        switch self {
        case .preparing: nil
        case .downloading(let value), .transcribing(let value): min(max(value, 0), 1)
        }
    }

    var label: String {
        switch self {
        case .preparing: "Preparing…"
        case .downloading: "Downloading language…"
        case .transcribing: "Transcribing…"
        }
    }
}

/// Speech to text on this Mac with SpeechAnalyzer and DictationTranscriber. The language model
/// is downloaded once by the system when it is missing; the audio never leaves the Mac.
enum VoiceTranscription {
    enum Failure: LocalizedError {
        case unsupportedLanguage(String)
        case unreadable(String)
        case nothingHeard

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage(let name): "Transcription in \(name) is not available on this Mac."
            case .unreadable(let reason): "The recording could not be read: \(reason)"
            case .nothingHeard: "No speech was recognized in the recording."
            }
        }
    }

    /// The text of the recording at `url`.
    ///
    /// - Throws: `Failure` for an unsupported language, an unreadable file or silence;
    ///   `CancellationError` when the task is cancelled; errors of the Speech framework
    ///   (for instance when the language model cannot be downloaded).
    nonisolated static func transcribe(url: URL, locale: Locale,
                                       progress: @escaping @Sendable (VoiceTaskProgress) -> Void) async throws -> String {
        guard let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
            throw Failure.unsupportedLanguage(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier)
        }
        let transcriber = DictationTranscriber(locale: supported, preset: .longDictation)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            progress(.downloading(0))
            let observation = request.progress.observe(\.fractionCompleted) { value, _ in
                progress(.downloading(value.fractionCompleted))
            }
            defer { observation.invalidate() }
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()

        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw Failure.unreadable(error.localizedDescription)
        }
        let duration = Double(file.length) / max(file.fileFormat.sampleRate, 1)
        progress(.transcribing(0))

        let collector = Task {
            var parts: [String] = []
            for try await result in transcriber.results where result.isFinal {
                parts.append(String(result.text.characters))
                if duration > 0 { progress(.transcribing(result.range.end.seconds / duration)) }
            }
            return parts.joined(separator: " ")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        do {
            try await withTaskCancellationHandler {
                if let end = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } onCancel: {
                collector.cancel()
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        let text = try await collector.value
        try Task.checkCancellation()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.nothingHeard }
        return trimmed
    }
}

// VoiceTaskDraft begin
/// A task draft read from dictated text: the first sentence is the title, everything is the
/// description, "@name" (or "agent name", "агент name" …) names the agent, and words such as
/// "urgent" or "срочно" mark the title as urgent.
struct VoiceTaskDraft: Equatable, Sendable {
    enum Failure: LocalizedError, Equatable {
        case empty
        var errorDescription: String? { "The recording has no words to make a task from." }
    }

    var title: String
    var description: String
    var agentName: String?
    var urgent: Bool

    static let urgentPrefix = "Urgent: "
    private static let urgentWords = ["urgent", "urgently", "asap", "critical", "immediately",
                                      "срочно", "срочная", "срочный", "срочное", "немедленно", "критично", "критическая"]
    private static let agentLeads = ["agent", "assign to", "for", "агент", "агенту", "назначь", "назначить", "для"]

    static func make(from transcript: String, agentNames: [String],
                     maxTitle: Int = 200, maxDescription: Int = 10_000) throws -> VoiceTaskDraft {
        var text = transcript.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.empty }

        let (agent, withoutMention) = mention(in: text, agentNames: agentNames)
        text = withoutMention

        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let urgent = words.contains { urgentWords.contains($0) }
        // An opening "Urgent," is said for the title only: the prefix replaces it.
        if urgent, let first = words.first, urgentWords.contains(first),
           let range = text.range(of: first, options: [.caseInsensitive, .anchored]) {
            text = String(text[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!—-").union(.whitespacesAndNewlines))
        }
        guard !text.isEmpty else { throw Failure.empty }

        let sentence = firstSentence(of: text)
        let base = capitalizedFirst(sentence)
        let title = clip((urgent ? urgentPrefix : "") + base, to: maxTitle)
        let description = text == sentence ? "" : clip(capitalizedFirst(text), to: maxDescription)
        return VoiceTaskDraft(title: title, description: description, agentName: agent, urgent: urgent)
    }

    /// The agent named in the text, and the text without the mention. "@name" wins; a name
    /// after "agent", "for", "агенту" … counts only when it is an agent of the room.
    static func mention(in text: String, agentNames: [String]) -> (String?, String) {
        let names = agentNames.sorted { $0.count > $1.count }
        func agent(named word: String) -> String? {
            let key = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?"))
            return names.first { $0.lowercased() == key }
        }
        var tokens = text.components(separatedBy: " ")
        for (index, token) in tokens.enumerated() where token.hasPrefix("@") {
            if let name = agent(named: String(token.dropFirst())) {
                tokens.remove(at: index)
                return (name, tidy(tokens.joined(separator: " ")))
            }
        }
        for lead in agentLeads {
            let leadWords = lead.split(separator: " ").map(String.init)
            for index in tokens.indices where index + leadWords.count < tokens.count {
                let slice = tokens[index..<(index + leadWords.count)].map {
                    $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?"))
                }
                guard slice == leadWords, let name = agent(named: tokens[index + leadWords.count]) else { continue }
                tokens.removeSubrange(index...(index + leadWords.count))
                return (name, tidy(tokens.joined(separator: " ")))
            }
        }
        return (nil, text)
    }

    private static func tidy(_ text: String) -> String {
        var text = text
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        for mark in [",", ".", "!", "?", ":", ";"] { text = text.replacingOccurrences(of: " " + mark, with: mark) }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:").union(.whitespacesAndNewlines))
    }

    private static func firstSentence(of text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        guard let end = line.firstIndex(where: { ".!?".contains($0) }) else {
            return line.trimmingCharacters(in: .whitespaces)
        }
        let sentence = line[..<end].trimmingCharacters(in: .whitespaces)
        return sentence.isEmpty ? line.trimmingCharacters(in: .whitespaces) : sentence
    }

    private static func capitalizedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// `text` within `limit` characters, cut at a word where possible and marked with "…".
    static func clip(_ text: String, to limit: Int) -> String {
        guard text.count > limit, limit > 1 else { return String(text.prefix(max(limit, 0))) }
        let head = text.prefix(limit - 1)
        let cut = head.lastIndex(of: " ").map { head[..<$0] } ?? head
        return cut.trimmingCharacters(in: .whitespaces) + "…"
    }
}
// VoiceTaskDraft end

/// Asks for a service name and adds `services/<name>/` to the project, keeping its structure document current.
enum ServicePrompt {
    @MainActor static func run(in project: String) {
        let alert = NSAlert()
        alert.messageText = InterfaceLanguage.current.text("Add a service")
        alert.informativeText = InterfaceLanguage.current.text("Creates services/<name> in the project, lists it in docs/STRUCTURE.md and adds its ignore rules.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "telegram-bot"
        alert.accessoryView = field
        alert.addButton(withTitle: InterfaceLanguage.current.text("Add"))
        alert.addButton(withTitle: InterfaceLanguage.current.text("Cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try ProjectLayout.addService(named: field.stringValue, at: URL(fileURLWithPath: project))
        } catch {
            let failure = NSAlert(error: error)
            failure.messageText = InterfaceLanguage.current.text("Could not add the service")
            failure.informativeText = "\(error)"
            failure.runModal()
        }
    }
}
