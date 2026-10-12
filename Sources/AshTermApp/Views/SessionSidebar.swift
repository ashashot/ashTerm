import AppKit
import AshCore
import SwiftUI

struct SessionSidebar: View {
    @Environment(SessionStore.self) private var store

    var body: some View {
        @Bindable var store = store
        List(selection: $store.selectedID) {
            if !store.sessions.isEmpty {
                Section("Активные") {
                    ForEach(store.sessions) { session in
                        SessionRow(session: session)
                            .tag(session.id)
                            .contextMenu {
                                Button("Новая сессия в этой папке") {
                                    store.newSession(in: session.summary.workingDirectory ?? session.workingDirectory)
                                }
                                Button("Завершить все процессы…") { store.requestStopJobs(session) }
                                    .disabled(session.summary.jobs.isEmpty)
                                Divider()
                                Button("Закрыть сессию") { store.requestClose(session) }
                            }
                    }
                }
            }
            HistorySections()
        }
        .listStyle(.sidebar)
        .searchable(text: $store.historySearch, placement: .sidebar, prompt: "Поиск в истории")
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
            if let status = session.status {
                StatusBadge(status: status, message: session.attention?.message)
            } else if let activity = summary.activity {
                Text(activity)
                    .foregroundStyle(.secondary)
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
        if !session.agentHistory.isEmpty {
            parts.append(Format.tokens(session.agentUsage.total) + " tok")
            parts.append(Format.dollars(session.agentCostUSD))
        }
        if !summary.ports.isEmpty { parts.append(summary.ports.map { ":\($0)" }.joined(separator: " ")) }
        return parts.joined(separator: " · ")
    }
}

struct StatusBadge: View {
    let status: SessionStatus
    var message: String?

    var body: some View {
        Label(title, systemImage: symbol)
            .foregroundStyle(color)
            .fontWeight(status == .needsAttention ? .semibold : .regular)
            .lineLimit(1)
            .help(message ?? title)
    }

    private var title: String {
        switch status {
        case .working: "работает"
        case .waitingForInput: "ждёт задания"
        case .needsAttention: "ждёт вас"
        }
    }

    private var symbol: String {
        switch status {
        case .working: "circle.dotted.circle"
        case .waitingForInput: "checkmark.circle"
        case .needsAttention: "bell.badge.fill"
        }
    }

    private var color: Color {
        switch status {
        case .working: .green
        case .waitingForInput: .purple
        case .needsAttention: .orange
        }
    }
}

enum Format {
    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    /// 950 → "950", 18_400 → "18.4k", 2_300_000 → "2.3M".
    static func tokens(_ value: Int) -> String {
        switch value {
        case ..<1_000: String(value)
        case ..<1_000_000: String(format: value < 10_000 ? "%.1fk" : "%.0fk", Double(value) / 1_000)
        default: String(format: "%.1fM", Double(value) / 1_000_000)
        }
    }

    static func dollars(_ value: Double?) -> String {
        guard let value else { return "$?" }
        return String(format: value < 10 ? "$%.2f" : "$%.0f", value)
    }

    static func percent(_ value: Double) -> String {
        String(format: "CPU %.0f%%", value)
    }

    static func git(_ git: GitStatus) -> String {
        var parts = [git.branch ?? "detached"]
        if git.isLinkedWorktree { parts.append("worktree") }
        if git.ahead > 0 { parts.append("↑\(git.ahead)") }
        if git.behind > 0 { parts.append("↓\(git.behind)") }
        let changed = git.staged + git.modified + git.untracked + git.conflicted
        if changed > 0 { parts.append("\(changed) изм.") }
        return parts.joined(separator: " ")
    }

    static func usage(_ row: SessionSummary.Row) -> String {
        [row.cpuPercent.map { String(format: "%.0f%%", $0) }, row.footprintBytes.map(bytes)]
            .compactMap(\.self)
            .joined(separator: " · ")
    }

    /// Russian plural: 1 процесс, 2 процесса, 5 процессов.
    static func count(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let mod10 = n % 10, mod100 = n % 100
        let word = mod10 == 1 && mod100 != 11 ? one
            : (2...4).contains(mod10) && !(12...14).contains(mod100) ? few : many
        return "\(n) \(word)"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : seconds >= 60 ? [.minute, .second] : [.second]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: max(seconds, 0)) ?? ""
    }

    static func timeRange(_ session: HistorySession) -> String {
        let start = session.startedAt.formatted(date: .omitted, time: .shortened)
        guard let end = session.endedAt else { return start }
        return "\(start)–\(end.formatted(date: .omitted, time: .shortened)) · \(duration(end.timeIntervalSince(session.startedAt)))"
    }

    static func historySummary(_ session: HistorySession) -> String {
        var parts = [timeRange(session)]
        if session.commandCount > 0 { parts.append(count(session.commandCount, "команда", "команды", "команд")) }
        if session.tokens > 0 { parts.append(dollars(session.costUSD)) }
        return parts.joined(separator: " · ")
    }

    static func abbreviatePath(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
