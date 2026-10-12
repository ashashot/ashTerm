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
                    Text("Ничего не найдено").foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Проекты · \(store.projects.reduce(0) { $0 + $1.projectCount })")
                    Spacer()
                    Button("Обновить", systemImage: "arrow.clockwise") { store.reloadProjects() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Пересканировать папку проектов")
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
            Button {
                store.quickLaunch(AgentCatalog.defaultPreset, in: node.path)
            } label: {
                ProjectLabel(node: node, markers: markers, isOpen: store.hasOpenSession(in: node.path))
            }
            .buttonStyle(.plain)
            .help("\(node.path)\nНажмите, чтобы запустить Claude Code")
            .contextMenu { projectMenu }
        }
    }

    @ViewBuilder
    private var projectMenu: some View {
        Button("Запустить Claude Code") { store.quickLaunch(AgentCatalog.defaultPreset, in: node.path) }
        if let resume = AgentCatalog.preset(id: "claude-continue") {
            Button("Продолжить последний разговор") { store.quickLaunch(resume, in: node.path) }
                .disabled(!node.markers.contains(.claudeHistory))
        }
        Button("Открыть сессию в папке") { store.newSession(in: node.path) }
        Divider()
        Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }
        Button("Копировать путь") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(node.path, forType: .string)
        }
    }

    @ViewBuilder
    private var groupMenu: some View {
        Button("Новый проект здесь…") { store.newProject(in: node.path) }
        Button("Открыть сессию в папке") { store.newSession(in: node.path) }
        Divider()
        Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }
    }
}

private struct ProjectLabel: View {
    let node: ProjectNode
    let markers: ProjectMarkers
    let isOpen: Bool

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
            if isOpen {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                    .help("Открыта сессия в этом проекте")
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
        if parts.isEmpty, markers.contains(.manifest) { parts.append("проект") }
        return parts.joined(separator: " · ")
    }
}
