import AshCore
import SwiftUI

struct SessionSidebar: View {
    @Environment(SessionStore.self) private var store

    var body: some View {
        @Bindable var store = store
        List(selection: $store.selectedID) {
            Section("Активные") {
                ForEach(store.sessions) { session in
                    SessionRow(session: session)
                        .tag(session.id)
                        .contextMenu {
                            Button("Новая сессия в этой папке") {
                                store.newSession(in: session.summary.workingDirectory ?? session.workingDirectory)
                            }
                            Divider()
                            Button("Закрыть сессию") { store.close(session) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button {
                store.newSessionFromCurrent()
            } label: {
                Label("Новая сессия", systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }
}

private struct SessionRow: View {
    let session: TerminalSession

    var body: some View {
        let summary = session.summary
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: summary.agents.isEmpty ? "terminal" : "sparkles")
                    .foregroundStyle(summary.agents.isEmpty ? Color.secondary : Color.purple)
                    .frame(width: 16)
                Text(session.displayName)
                    .fontWeight(.medium)
                    .lineLimit(1)
            }
            if let git = summary.git {
                Label(git.branch ?? "detached", systemImage: "arrow.triangle.branch")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(git.isDirty ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }
            if let activity = summary.activity {
                Text(activity)
                    .foregroundStyle(summary.agents.isEmpty ? Color.secondary : Color.purple)
                    .lineLimit(1)
            }
            Text(metrics(summary))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .font(.callout)
        .padding(.vertical, 3)
    }

    private func metrics(_ summary: SessionSummary) -> String {
        var parts = [Format.percent(summary.cpuPercent), Format.bytes(summary.footprintBytes)]
        if !summary.ports.isEmpty { parts.append(summary.ports.map { ":\($0)" }.joined(separator: " ")) }
        return parts.joined(separator: " · ")
    }
}

enum Format {
    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    static func percent(_ value: Double) -> String {
        String(format: "CPU %.0f%%", value)
    }

    static func abbreviatePath(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
