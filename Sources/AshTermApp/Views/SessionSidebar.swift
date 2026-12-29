import AppKit
import AshCore
import SwiftUI

struct SessionSidebar: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.showHistoryInSidebar) private var showHistory = false

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            List(selection: $store.sidebarSelection) {
                SidebarShortcuts()
                ProjectsSection()
                if showHistory { HistorySections() }
            }
            .listStyle(.sidebar)
            .searchable(text: $store.historySearch, placement: .sidebar, prompt: showHistory ? "Search history" : "Search")
            .clipped()

            SidebarLimits()
            sessionActions
            Divider().padding(.horizontal, DesignTokens.Spacing.md)
            // Settings at the foot of the sidebar, as in docs/mockups/31-session.png.
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
                    .font(.system(size: DesignTokens.TextSize.control, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.vertical, DesignTokens.Spacing.xs)
            .help("Settings (⌘,)")
        }
    }

    private var sessionActions: some View {
        HStack {
            Button {
                store.newSessionFromCurrent()
            } label: {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "plus")
                    Text("New session")
                    Spacer(minLength: 4)
                    Text("⌘T").foregroundStyle(.secondary)
                }
                .font(.system(size: DesignTokens.TextSize.control, weight: .medium))
                .padding(.horizontal, DesignTokens.Spacing.sm)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: DesignTokens.Radius.card))
                .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).strokeBorder(.separator))
                .contentShape(Rectangle())
            }
            .help("Open a new shell session (⌘T)")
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
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }
}

/// The top group of the sidebar (docs/mockups/31-session.png and SPEC-2.0-additions):
/// Mission Control, the project chat, history and the spending report. Each opens what
/// already exists; nothing here is selectable in the list.
private struct SidebarShortcuts: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Preferences.showHistoryInSidebar) private var showHistory = false
    @AppStorage(ProjectTab.key) private var projectTab = ProjectTab.overview
    @State private var showingMissionControl = false

    var body: some View {
        Section {
            if !store.projects.isEmpty {
                row("Mission Control", symbol: "rectangle.3.group", help: "Every project at a glance") {
                    showingMissionControl = true
                }
                .sheet(isPresented: $showingMissionControl) { MissionControl() }
            }
            let chatProject = self.chatProject
            row("Project chat", symbol: "bubble.left.and.bubble.right",
                help: chatProject.map { "Open the chat of \(URL(fileURLWithPath: $0).lastPathComponent)" }
                    ?? "No project has a room yet") {
                guard let chatProject else { return }
                projectTab = .chat
                store.sidebarSelection = chatProject
            }
            .disabled(chatProject == nil)
            row("History", symbol: "clock.arrow.circlepath",
                help: showHistory ? "Hide closed sessions" : "Show closed sessions in the sidebar",
                isOn: showHistory) {
                showHistory.toggle()
            }
            row("Spending report", symbol: "chart.bar", help: "Spending report (⇧⌘R)") {
                openWindow(id: "report")
            }
        }
    }

    /// The selected project, the project of the selected session, or the first one with a room.
    private var chatProject: String? {
        if let project = store.selectedProject, store.rooms[project] != nil { return project }
        if let session = store.selected {
            if let project = store.roomAgent(of: session)?.project { return project }
            let directory = session.summary.workingDirectory ?? session.workingDirectory
            if let project = store.rooms.keys.filter({ directory == $0 || directory.hasPrefix($0 + "/") })
                .max(by: { $0.count < $1.count }) {
                return project
            }
        }
        return store.projects.flatMap(\.projectTree).map(\.path).first { store.rooms[$0] != nil }
    }

    private func row(_ title: String, symbol: String, help: String, isOn: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: DesignTokens.TextSize.control, weight: .medium))
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityValue(isOn ? "On" : "")
    }
}

struct StatusBadge: View {
    let status: SessionStatus
    var message: String?

    var body: some View {
        let style = DesignTokens.StatusStyle(status)
        StatusLabel(style: style, emphasized: status == .needsAttention)
            .help(message ?? style.title)
    }
}

enum Format {
    static var locale: Locale { InterfaceLanguage.current.locale }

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

// SidebarQuota begin
struct SidebarQuota: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        let label: String
        let used: Double
        let reset: Date?

        enum Level { case low, medium, high }

        var remaining: Double { 100 - used }

        var level: Level {
            switch remaining {
            case ..<20: .low
            case ..<50: .medium
            default: .high
            }
        }
    }

    let updated: Date
    let windows: [Window]

    var remainingDuration: Int? {
        windows.first?.reset.map { Int($0.timeIntervalSince(updated).rounded()) }
    }

    /// A future reset alone does not make an old reading current.
    func report(_ provider: String, at now: Date) -> String {
        let stamp = updated.ISO8601Format()
        guard (0..<3600).contains(now.timeIntervalSince(updated)), let quota = current(at: now) else {
            return "\(provider): unknown (last update \(stamp))"
        }
        let limits = quota.windows.map { window in
            let percent = window.remaining.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX")))
            return "\(window.label) \(percent)% left, reset \(window.reset?.ISO8601Format() ?? "unknown")"
        }
        return "\(provider): \(limits.joined(separator: "; ")) (updated \(stamp))"
    }

    func current(at now: Date) -> SidebarQuota? {
        let valid = windows.filter {
            (0...100).contains($0.used) && ($0.reset ?? updated.addingTimeInterval(3600)) > now
        }
        return valid.isEmpty ? nil : SidebarQuota(updated: updated, windows: valid)
    }

    // Ignore context usage, which Gemini also prints as a percentage.
    static func gemini(screen: String, at now: Date) -> SidebarQuota? {
        guard screen.localizedCaseInsensitiveContains("resets in") || screen.contains("Usage limit:") else { return nil }
        let lines = screen.lowercased().split(separator: "\n")
        for index in lines.indices.reversed() {
            let line = lines[index]
            guard let match = line.firstMatch(of: /\b(?:(\d{1,3})% used|limit reached)\b/) else { continue }
            let suffix = line[match.range.upperBound...]
            var reset: Date?
            if let duration = suffix.prefixMatch(of: /(?: \(limit resets in |, resets in )(?:(\d{1,2})h)? *(?:(\d{1,2})m)?/),
               duration.1 != nil || duration.2 != nil {
                let hours = duration.1.flatMap { Int($0) } ?? 0
                let minutes = duration.2.flatMap { Int($0) } ?? 0
                guard hours <= 24, minutes < 60 else { continue }
                reset = now.addingTimeInterval(Double(hours * 3600 + minutes * 60))
            } else if lines.dropFirst(index + 1).first?.contains("usage limit:") != true {
                continue
            }
            let used = match.1.flatMap { Double($0) } ?? 100
            return SidebarQuota(updated: now, windows: [.init(label: "Day", used: used, reset: reset)]).current(at: now)
        }
        return nil
    }

    private struct Event: Decodable {
        struct Payload: Decodable {
            struct Limits: Decodable {
                struct Value: Decodable {
                    let used_percent: Double
                    let window_minutes: Int
                    let resets_at: Double?
                }
                let limit_id: String?
                let primary: Value?
                let secondary: Value?
            }
            let type: String
            let rate_limits: Limits?
        }
        let timestamp: String
        let payload: Payload
    }

    static func codex(tail: Data) -> SidebarQuota? {
        let decoder = JSONDecoder()
        let marker = Data("\"token_count\"".utf8)
        for line in tail.split(separator: 10).reversed() {
            guard line.range(of: marker) != nil,
                  let event = try? decoder.decode(Event.self, from: line),
                  event.payload.type == "token_count", let limits = event.payload.rate_limits,
                  limits.limit_id == nil || limits.limit_id == "codex",
                  let date = try? Date(event.timestamp, strategy: .iso8601) else { continue }
            let windows = [limits.primary, limits.secondary].compactMap { value -> Window? in
                guard let value, value.window_minutes > 0 else { return nil }
                let minutes = value.window_minutes
                let label = minutes.isMultiple(of: 1440) ? "\(minutes / 1440)d"
                    : minutes.isMultiple(of: 60) ? "\(minutes / 60)h" : "\(minutes)m"
                return Window(label: label, used: value.used_percent, reset: value.resets_at.map(Date.init(timeIntervalSince1970:)))
            }
            if !windows.isEmpty { return SidebarQuota(updated: date, windows: windows) }
        }
        return nil
    }

    // Resumed threads may still be in an older date directory. Only read bounded
    // tails of recently modified rollouts, and never retain conversation text.
    static func latestCodex(in directory: URL, now: Date) -> SidebarQuota? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys),
                                                        options: [.skipsHiddenFiles]) else { return nil }
        var recent: [(URL, Date)] = []
        for case let url as URL in files where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink == false, let date = values.contentModificationDate,
                  now.timeIntervalSince(date) < 7 * 86400 else { continue }
            recent.append((url, date))
        }
        var newest: SidebarQuota?
        for (file, modified) in recent.sorted(by: { $0.1 > $1.1 }).prefix(8) {
            if let newest, modified < newest.updated { break }
            guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            do {
                let size = try handle.seekToEnd()
                try handle.seek(toOffset: size - min(size, 512 * 1024))
                guard let data = try handle.read(upToCount: 512 * 1024), let quota = codex(tail: data),
                      quota.updated > (newest?.updated ?? .distantPast) else { continue }
                newest = quota
            } catch { continue }
        }
        return newest?.current(at: now)
    }
}

/// One provider's limits as the phone remote receives them.
struct ProviderLimits: Encodable, Equatable, Sendable {
    struct Window: Encodable, Equatable, Sendable {
        let label: String
        let remaining: Double
        let resetsAt: Date?
    }

    let name: String
    /// What to do to get data, shown when there are no windows.
    let hint: String
    let updatedAt: Date?
    let windows: [Window]

    init(name: String, hint: String, quota: SidebarQuota?) {
        self.name = name
        self.hint = hint
        updatedAt = quota?.updated
        windows = quota?.windows.map { .init(label: $0.label, remaining: $0.remaining, resetsAt: $0.reset) } ?? []
    }
}
// SidebarQuota end

enum TaskQuotaProvider: String, CaseIterable {
    case claude = "Claude"
    case codex = "Codex"
    case gemini = "Gemini"

    init?(presetID: String) {
        guard let preset = AgentCatalog.preset(id: presetID) else { return nil }
        self.init(preset: preset)
    }

    init?(preset: AgentPreset) {
        guard !preset.usesLocalModel else { return nil }
        switch preset.executable {
        case "claude": self = .claude
        case "codex": self = .codex
        case "gemini": self = .gemini
        default: return nil
        }
    }

    func weightKey(_ project: String) -> String { "taskProviderWeight:\(rawValue):" + project }
}

extension SidebarQuota {
    enum Hint {
        static let claude = "Start Claude Code from ashTerm."
        static let codex = "Waiting for Codex to report usage in its session log."
        static let gemini = "Run /stats in Gemini CLI to display quota usage."
    }

    /// The Claude and Codex limits, read from disk.
    @concurrent static func load(claude: Bool, codex: Bool) async -> (claude: SidebarQuota?, codex: SidebarQuota?) {
        let now = Date()
        var snapshot: SidebarQuota?
        if claude, let limits = UsageLimits.load() {
            let windows: [Window] = [
                limits.fiveHour.map { .init(label: "5h", used: $0.usedPercent, reset: $0.resetsAt) },
                limits.sevenDay.map { .init(label: "7d", used: $0.usedPercent, reset: $0.resetsAt) }
            ].compactMap { $0 }
            snapshot = SidebarQuota(updated: limits.updatedAt, windows: windows).current(at: now)
        }
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        return (snapshot, codex ? latestCodex(in: home.appendingPathComponent("sessions"), now: now) : nil)
    }

    @MainActor static func gemini(in sessions: [TerminalSession]) -> SidebarQuota? {
        sessions.compactMap(\.geminiQuota).max { $0.updated < $1.updated }?.current(at: Date())
    }
}

extension Preferences {
    static let showClaudeLimits = "showClaudeLimits"
    static let showCodexLimits = "showCodexLimits"
    static let showGeminiLimits = "showGeminiLimits"
}

private struct SidebarLimits: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.showClaudeLimits) private var showClaude = true
    @AppStorage(Preferences.showCodexLimits) private var showCodex = true
    @AppStorage(Preferences.showGeminiLimits) private var showGemini = true
    @AppStorage("sidebarLimitsExpanded") private var expanded = true
    @State private var claude: SidebarQuota?
    @State private var codex: SidebarQuota?
    @State private var gemini: SidebarQuota?

    var body: some View {
        if showClaude || showCodex || showGemini {
            VStack(alignment: .leading, spacing: 5) {
                Divider()
                // Collapsible, as in docs/mockups/SPEC-2.0-additions.md (Sidebar).
                Button {
                    expanded.toggle()
                } label: {
                    HStack {
                        Text("Limits remaining").fontWeight(.medium)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide the limits" : "Show the limits")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if expanded && showClaude {
                    QuotaRow(name: "Claude", quota: claude, hint: SidebarQuota.Hint.claude)
                }
                if expanded && showCodex {
                    QuotaRow(name: "Codex", quota: codex, hint: SidebarQuota.Hint.codex)
                }
                if expanded && showGemini {
                    QuotaRow(name: "Gemini", quota: gemini, hint: SidebarQuota.Hint.gemini)
                }
            }
            .font(.caption)
            .padding(.horizontal, DesignTokens.Spacing.md)
            .task(id: [showClaude, showCodex, showGemini]) {
                while !Task.isCancelled {
                    let values = await SidebarQuota.load(claude: showClaude, codex: showCodex)
                    guard !Task.isCancelled else { return }
                    (claude, codex) = values
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            .task(id: showGemini) {
                guard showGemini else { return }
                while !Task.isCancelled {
                    gemini = SidebarQuota.gemini(in: store.sessions)
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
    }
}

private struct QuotaRow: View {
    let name: String
    let quota: SidebarQuota?
    let hint: String

    var body: some View {
        HStack(spacing: 6) {
            Text(name).frame(width: 46, alignment: .leading)
            if let quota {
                VStack(spacing: 3) {
                    ForEach(quota.windows, id: \.label) { window in
                        QuotaBar(window: window)
                    }
                }
            } else {
                Spacer(minLength: 0)
                Text("No data").foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .help(details)
    }

    private var details: String {
        guard let quota else { return hint }
        let resets = quota.windows.compactMap { window in
            window.reset.map { "\(window.label) resets \(Format.dateTime($0))" }
        }
        return (["Updated \(Format.dateTime(quota.updated))"] + resets).joined(separator: "\n")
    }
}

private struct QuotaBar: View {
    let window: SidebarQuota.Window

    private var color: Color {
        switch window.level {
        case .low: .red
        case .medium: .orange
        case .high: .green
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(window.label)
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .leading)
            GeometryReader { proxy in
                Capsule()
                    .fill(color.opacity(0.18))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(color)
                            .frame(width: proxy.size.width * window.remaining / 100)
                    }
            }
            .frame(height: 6)
            Text("\(Int(window.remaining))%")
                .foregroundStyle(color)
                .frame(width: 36, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(window.label), \(Int(window.remaining))% remaining")
    }
}
