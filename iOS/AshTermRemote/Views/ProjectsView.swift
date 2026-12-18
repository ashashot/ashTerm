import SwiftUI

/// Projects that have rooms, newest conversation first; each opens its chat.
struct ProjectsView: View {
    @Environment(RemoteModel.self) private var model

    var body: some View {
        @Bindable var navigation = Navigation.shared
        NavigationStack(path: $navigation.projects) {
            Group {
                if let state = model.state {
                    if state.projects.isEmpty {
                        ContentUnavailableView("No rooms yet", systemImage: "bubble.left.and.bubble.right",
                                               description: Text("Add agents to a project's room in ashTerm to chat with them here."))
                    } else {
                        List(state.projects) { project in
                            NavigationLink(value: Navigation.ProjectScreen.chat(project.path)) {
                                ProjectRow(project: project)
                            }
                        }
                        .refreshable { await model.refreshState() }
                    }
                } else {
                    ConnectingView()
                }
            }
            .navigationTitle("Chats")
            .navigationDestination(for: Navigation.ProjectScreen.self) { screen in
                switch screen {
                case .chat(let path): ChatView(projectPath: path)
                case .tasks(let path, let task): ProjectTasksView(projectPath: path, revealedTask: task)
                }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionDot() } }
        }
    }
}

struct ProjectRow: View {
    let project: API.Project

    private var subtitle: String {
        guard let last = project.lastMessage else { return "\(project.agents.count) agents" }
        let who = last.mine ? "You" : last.from.components(separatedBy: " · ").first ?? last.from
        return "\(who): \(last.text)"
    }

    var body: some View {
        HStack(spacing: 12) {
            Avatar(name: project.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).font(.headline).lineLimit(1)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                if let last = project.lastMessage {
                    Text(last.date, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if project.waiting > 0 {
                    Pill(text: "\(project.waiting) waiting", kind: .attention)
                } else if project.workingCount > 0 {
                    Pill(text: "\(project.workingCount) working", kind: .working)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct Avatar: View {
    let name: String

    static func initials(_ name: String) -> String {
        let letters = name.unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        let cleaned = String(letters).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "?" : String(cleaned.prefix(2)).uppercased()
    }

    var body: some View {
        Text(Self.initials(name))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(Color.accentColor, in: .circle)
            .accessibilityHidden(true)
    }
}

struct Pill: View {
    enum Kind { case plain, attention, working }
    let text: String
    var kind: Kind = .plain

    var body: some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .foregroundStyle(kind == .attention ? Color.black : kind == .working ? Color.accentColor : .secondary)
            .background(background, in: .capsule)
    }

    private var background: Color {
        switch kind {
        case .plain: Color.secondary.opacity(0.18)
        case .attention: Color.orange
        case .working: Color.accentColor.opacity(0.2)
        }
    }
}

struct ConnectingView: View {
    @Environment(RemoteModel.self) private var model

    var body: some View {
        if case let .offline(reason) = model.connection {
            ContentUnavailableView {
                Label("Not connected", systemImage: "wifi.exclamationmark")
            } description: {
                Text(reason)
            } actions: {
                Button("Try Again") { Task { await model.refreshState() } }
            }
        } else {
            ProgressView("Connecting…")
        }
    }
}
