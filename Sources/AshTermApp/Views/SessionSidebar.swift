import AppKit
import AshCore
import SwiftUI

struct SessionSidebar: View {
    @Environment(SessionStore.self) private var store
    @AppStorage("activeSectionExpanded") private var activeExpanded = true
    @AppStorage(Preferences.showHistoryInSidebar) private var showHistory = false

    var body: some View {
        @Bindable var store = store
        List(selection: $store.sidebarSelection) {
            if !store.sessions.isEmpty {
                Section("Активные · \(store.tabs.count)", isExpanded: $activeExpanded) {
                    ForEach(store.tabs) { session in
                        SessionRow(session: session, panes: store.panes(ofTab: session.id))
                            .tag(session.id)
                            .contextMenu {
                                Button("Новая сессия в этой папке") {
                                    store.newSession(in: session.summary.workingDirectory ?? session.workingDirectory)
                                }
                                Button("Завершить все процессы…") { store.requestStopJobs(inTab: session) }
                                Divider()
                                Button("Закрыть сессию") { store.requestCloseTab(session) }
                            }
                    }
                }
            }
            ProjectsSection()
            if showHistory { HistorySections() }
        }
        .listStyle(.sidebar)
        .searchable(text: $store.historySearch, placement: .sidebar, prompt: showHistory ? "Search history" : "Search projects")
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    store.newSessionFromCurrent()
                } label: {
                    Label("Новая сессия", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if showHistory {
                    Button("Стереть историю", systemImage: "trash") {
                        store.isConfirmingClearHistory = true
                    }
                    .labelStyle(.iconOnly)
                    .help("Стереть историю сессий")
                    .disabled(store.history.isEmpty)
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }
}

private struct SessionRow: View {
    let session: TerminalSession
    /// All panes of the tab, the row sums them up.
    let panes: [TerminalSession]
    @Environment(SessionStore.self) private var store

    var body: some View {
        // A tab is named after its first agent, wherever the pane is.
        let label = panes.lazy.map { store.label(for: $0) }.first { $0.detail != nil } ?? store.label(for: session)
        let summaries = panes.map(\.summary)
        let hasAgents = summaries.contains { !$0.agents.isEmpty }
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: label.icon ?? (hasAgents ? "sparkles" : "terminal"))
                    .foregroundStyle(hasAgents ? Color.purple : Color.secondary)
                    .frame(width: 16)
                Text(label.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                if panes.count > 1 {
                    Text("\(panes.count)")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .background(.quaternary, in: Capsule())
                        .help(Format.count(panes.count, "панель", "панели", "панелей"))
                }
            }
            if let detail = label.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(detail)
            }
            if let git = session.summary.git {
                Label(git.branch ?? "detached", systemImage: "arrow.triangle.branch")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(git.isDirty ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }
            if let (status, message) = mostUrgentStatus {
                StatusBadge(status: status, message: message)
            } else if label.detail == nil, let activity = summaries.lazy.compactMap(\.activity).first {
                Text(activity)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(metrics(summaries))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .font(.callout)
        .padding(.vertical, 3)
    }

    private var mostUrgentStatus: (SessionStatus, String?)? {
        let order: [SessionStatus] = [.needsAttention, .waitingForInput, .working]
        for status in order {
            if let pane = panes.first(where: { $0.status == status }) { return (status, pane.attention?.message) }
        }
        return nil
    }

    private func metrics(_ summaries: [SessionSummary]) -> String {
        let cpu = summaries.reduce(0) { $0 + $1.cpuPercent }
        let memory = summaries.reduce(UInt64(0)) { $0 + $1.footprintBytes }
        var parts = [Format.percent(cpu), Format.bytes(memory)]
        let ports = Array(Set(summaries.flatMap(\.ports))).sorted()
        if !ports.isEmpty { parts.append(ports.map { ":\($0)" }.joined(separator: " ")) }
        let withAgents = panes.filter { !$0.agentHistory.isEmpty }
        if !withAgents.isEmpty {
            let tokens = withAgents.reduce(0) { $0 + $1.agentUsage.total }
            let cost = withAgents.reduce(Double?(0)) { total, pane in
                guard let total, let cost = pane.agentCostUSD else { return nil }
                return total + cost
            }
            parts.append(Format.tokens(tokens) + " tok")
            if withAgents.contains(where: \.billsByAPI) { parts.append(Format.dollars(cost)) }
        }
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
    /// The interface is Russian, so dates are too, whatever the system language is.
    static let locale = Locale(identifier: "ru_RU")

    /// 15:55:36
    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: locale))
    }

    /// 15:55
    static func shortTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }

    /// 12 окт. 2026 г., 15:55
    static func dateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
    }

    /// «15 часов назад», «вчера»
    static func relative(_ date: Date) -> String {
        date.formatted(Date.RelativeFormatStyle(presentation: .named, locale: locale))
    }

    /// 12 окт.
    static func dayMonth(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated))
    }

    /// 12 октября, or 12 октября 2025 for another year.
    static func day(_ date: Date) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return date.formatted(Date.FormatStyle(locale: locale).day().month(.wide).year(sameYear ? .omitted : .defaultDigits))
    }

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
        var calendar = Calendar.current
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : seconds >= 60 ? [.minute, .second] : [.second]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: max(seconds, 0)) ?? ""
    }

    static func timeRange(_ session: HistorySession) -> String {
        let start = shortTime(session.startedAt)
        guard let end = session.endedAt else { return start }
        return "\(start)–\(shortTime(end)) · \(duration(end.timeIntervalSince(session.startedAt)))"
    }

    static func historySummary(_ session: HistorySession) -> String {
        var parts = [timeRange(session)]
        if session.commandCount > 0 { parts.append(count(session.commandCount, "команда", "команды", "команд")) }
        if session.tokens > 0 {
            parts.append(session.costUSD > 0 ? dollars(session.costUSD) : tokens(session.tokens) + " tok")
        }
        return parts.joined(separator: " · ")
    }

    static func abbreviatePath(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
