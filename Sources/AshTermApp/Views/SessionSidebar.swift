import AppKit
import AshCore
import SwiftUI

struct SessionSidebar: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.showHistoryInSidebar) private var showHistory = false

    var body: some View {
        @Bindable var store = store
        List(selection: $store.sidebarSelection) {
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
                    Label("New Session", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if showHistory {
                    Button("Clear History", systemImage: "trash") {
                        store.isConfirmingClearHistory = true
                    }
                    .labelStyle(.iconOnly)
                    .help("Clear session history")
                    .disabled(store.history.isEmpty)
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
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
        case .working: "working"
        case .waitingForInput: "waiting for a task"
        case .needsAttention: "waiting for you"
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
    /// The interface is English, so dates are too, whatever the system language is.
    static let locale = Locale(identifier: "en_US")

    /// 15:55:36
    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: locale))
    }

    /// 15:55
    static func shortTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }

    /// Oct 12, 2026 at 3:55 PM
    static func dateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
    }

    /// "15 hours ago", "yesterday"
    static func relative(_ date: Date) -> String {
        date.formatted(Date.RelativeFormatStyle(presentation: .named, locale: locale))
    }

    /// Oct 12
    static func dayMonth(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated))
    }

    /// October 12, or October 12, 2025 for another year.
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
        if changed > 0 { parts.append("\(changed) changed") }
        return parts.joined(separator: " ")
    }

    static func usage(_ row: SessionSummary.Row) -> String {
        [row.cpuPercent.map { String(format: "%.0f%%", $0) }, row.footprintBytes.map(bytes)]
            .compactMap(\.self)
            .joined(separator: " · ")
    }

    /// 1 process, 2 processes.
    static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) \(n == 1 ? one : many)"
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
        if session.commandCount > 0 { parts.append(count(session.commandCount, "command", "commands")) }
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
