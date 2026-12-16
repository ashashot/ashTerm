import AppKit
import AshCore
import SwiftUI

/// Sidebar section with the projects found in the projects folder, grouped as on disk.
struct ProjectsSection: View {
    @Environment(SessionStore.self) private var store
    @AppStorage("projectsSectionExpanded") private var isExpanded = true

    @State private var showingMissionControl = false

    var body: some View {
        let nodes = filtered(store.projects, by: store.historySearch)
        if !store.projects.isEmpty {
            Section(isExpanded: $isExpanded) {
                Button("Mission Control", systemImage: "rectangle.3.group") {
                    showingMissionControl = true
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $showingMissionControl) { MissionControl() }
                ForEach(nodes) { node in
                    ProjectTreeRow(node: node)
                }
                if nodes.isEmpty {
                    Text("Nothing found").foregroundStyle(.secondary)
                }
            } header: {
                let count = store.projects.reduce(0) { $0 + $1.projectCount }
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text("Projects")
                        .help("\(count) projects in the projects folder")
                    Spacer()
                    Button("New Project…", systemImage: "folder.badge.plus") { store.presentedSheet = .newProject }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("New project (⇧⌘N)")
                }
                // The folder is watched, so a manual rescan stays out of the header.
                .contextMenu {
                    Button("Refresh Projects") { store.reloadProjects() }
                }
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

private struct ProjectTreeRow: View {
    let node: ProjectNode
    @Environment(SessionStore.self) private var store
    @State private var isExpanded = false

    var body: some View {
        switch node.kind {
        case .group:
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(node.children) { ProjectTreeRow(node: $0) }
            } label: {
                Label {
                    HStack {
                        Text(node.name).lineLimit(1)
                        Spacer()
                        Text(String(node.projectCount)).foregroundStyle(.tertiary).monospacedDigit()
                    }
                } icon: {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                }
                .contextMenu { groupMenu }
            }
        case .project(let markers):
            let room = store.rooms[node.path]
            let label = ProjectLabel(node: node, markers: markers, isOpen: store.hasOpenSession(in: node.path),
                                     roomCount: room?.agents.count ?? 0)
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
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(node.path, forType: .string)
        }
        Button("Refresh Projects") { store.reloadProjects() }
    }

    @ViewBuilder
    private var groupMenu: some View {
        Button("New Project Here…") { store.newProject(in: node.path) }
        Button("Open a Session in the Folder") { store.newSession(in: node.path) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }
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

/// One line per project, as in docs/mockups/31-session.png: folder, name and the open-session dot.
/// Markers, last Claude use and the room size go to the help tag to keep the list calm.
private struct ProjectLabel: View {
    let node: ProjectNode
    let markers: ProjectMarkers
    let isOpen: Bool
    /// Agents living in the project room, 0 when there is no room.
    let roomCount: Int

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
            Text(node.name)
                .font(.system(size: DesignTokens.TextSize.body, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if isOpen {
                Circle().fill(Color.green).frame(width: 6, height: 6)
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
    let spend: Double
    let budget: Double?
    let status: String?

    var overBudget: Bool { budget.map { $0 > 0 && spend >= $0 } ?? false }
    var blocked: [ProjectTask] { tasks.filter { $0.status == .blocked } }

    func unattended(roster: Roster, running: Set<String>) -> [ProjectTask] {
        let connected = Set(roster.agents.compactMap { agent -> String? in
            guard let session = agent.sessionID, running.contains(session) else { return nil }
            return agent.id
        })
        return tasks.filter { task in
            task.status == .inProgress && !connected.contains(task.agentID ?? "")
        }
    }

    init(node: ProjectNode, roster: Roster, records: [UsageRecord], since start: Date) {
        id = node.path
        name = node.name
        let state = ProjectState.load(project: node.path)
        budget = state.monthlyBudgetUSD
        status = state.note?.text
        let directories = [node.path] + roster.agents.map(\.directory)
        spend = ProjectSpend.of(records, directories: directories, since: start).totalUSD
        do {
            tasks = try ProjectTaskStore.load(project: node.path).map { $0.normalized(in: roster) }
            taskError = nil
        } catch {
            tasks = []
            taskError = error.localizedDescription
        }
    }
}

private struct MissionControl: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var projects: [MissionProject]?
    @State private var attentionOnly = false
    @State private var search = ""

    private var visible: [MissionProject] {
        let running = Set(store.sessions.filter(\.isRunning).map(\.id))
        return (projects ?? []).filter { project in
            let needsAttention = project.overBudget || project.taskError != nil ||
                !project.blocked.isEmpty || !store.approvals(in: project.id).isEmpty ||
                !project.unattended(roster: store.rooms[project.id] ?? Roster(), running: running).isEmpty
            return (!attentionOnly || needsAttention) &&
                (search.isEmpty || project.id.localizedCaseInsensitiveContains(search))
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
            Text("Monthly spend includes subscription usage estimated at API prices. Open a project to adjust its budget or pause agents.")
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
                    nodes.map { MissionProject(node: $0, roster: rooms[$0.path] ?? Roster(), records: records, since: start) }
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
        let working = agents.filter { store.activity(of: $0) == .working }
        let approvals = store.approvals(in: project.id).count
        let done = project.tasks.filter { $0.status == .done }.count
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(project.name).font(.headline)
                Spacer()
                let limit = project.budget.map { " / " + Format.dollars($0) } ?? ""
                Text(Format.dollars(project.spend) + limit)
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
