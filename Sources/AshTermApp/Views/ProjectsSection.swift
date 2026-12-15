import AppKit
import AshCore
import SwiftUI

/// Sidebar section with the projects found in the projects folder, grouped as on disk.
struct ProjectsSection: View {
    @Environment(SessionStore.self) private var store
    @AppStorage("projectsSectionExpanded") private var isExpanded = true

    var body: some View {
        let nodes = filtered(store.projects, by: store.historySearch)
        if !store.projects.isEmpty {
            Section(isExpanded: $isExpanded) {
                ForEach(nodes) { node in
                    ProjectTreeRow(node: node)
                }
                if nodes.isEmpty {
                    Text("Nothing found").foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Projects · \(store.projects.reduce(0) { $0 + $1.projectCount })")
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise") { store.reloadProjects() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Rescan the projects folder")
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
                .help("\(node.path)\nClick to open the project overview")
                .contextMenu { projectMenu }
                .tag(node.path)
            if let room, !room.agents.isEmpty {
                DisclosureGroup(isExpanded: $isExpanded) {
                    ForEach(room.rooms) { group in
                        if room.rooms.count > 1 {
                            Text(group.name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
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
    }

    @ViewBuilder
    private var groupMenu: some View {
        Button("New Project Here…") { store.newProject(in: node.path) }
        Button("Open a Session in the Folder") { store.newSession(in: node.path) }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }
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
            HStack(spacing: 6) {
                Image(systemName: store.role(id: agent.roleID)?.icon ?? "cpu")
                    .foregroundStyle(.purple)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(agent.name).lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                RoomStatusBadge(activity: store.activity(of: agent))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(session != nil ? "Show the agent's session"
              : problem.map { "The agent's session is closed. \($0)." }
              ?? "The agent's session is closed: click to start a new session with the same role")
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

private struct ProjectLabel: View {
    let node: ProjectNode
    let markers: ProjectMarkers
    let isOpen: Bool
    /// Agents living in the project room, 0 when there is no room.
    let roomCount: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: markers.isClaudeProject ? "sparkles" : markers.contains(.otherAgents) ? "cpu" : "shippingbox")
                .foregroundStyle(markers.isClaudeProject ? Color.purple : Color.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(node.name).lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if roomCount > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "person.2.fill")
                    Text(String(roomCount))
                }
                .font(.caption2)
                .foregroundStyle(.purple)
                .help("Agents in the room: \(roomCount)")
            }
            if isOpen {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                    .help("A session is open in this project")
            }
        }
        .contentShape(Rectangle())
    }

    private var subtitle: String {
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
