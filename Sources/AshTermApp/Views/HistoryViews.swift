import AppKit
import AshCore
import SwiftUI

/// Everything stored about one closed session, loaded on demand.
struct HistoryDetails {
    var commands: [HistoryCommand] = []
    var agents: [HistoryAgent] = []
    var processes: [HistoryProcess] = []
    var events: [HistoryEvent] = []
    var output: String?

    static func load(_ session: HistorySession, from store: HistoryStore?) async -> HistoryDetails {
        guard let store else { return HistoryDetails() }
        var details = HistoryDetails()
        details.commands = (try? await store.commands(sessionID: session.id)) ?? []
        details.agents = (try? await store.agents(sessionID: session.id)) ?? []
        details.processes = (try? await store.processes(sessionID: session.id)) ?? []
        details.events = (try? await store.events(sessionID: session.id)) ?? []
        if let path = session.outputPath {
            details.output = try? String(contentsOfFile: path, encoding: .utf8)
        }
        return details
    }
}

// MARK: - Sidebar

/// "Сегодня", "Вчера", then dated sections, newest first. Each day folds away; by default only
/// today is open, so a long history doesn't push everything else out of the sidebar.
struct HistorySections: View {
    @Environment(SessionStore.self) private var store
    /// Days whose state differs from the default, as `yyyy-MM-dd`, prefixed with `+` (opened) or `-` (folded).
    @AppStorage("historyFoldedDays") private var overrides = ""

    var body: some View {
        let groups = Dictionary(grouping: store.history) { Calendar.current.startOfDay(for: $0.startedAt) }
        let days = groups.keys.sorted(by: >)
        ForEach(days, id: \.self) { day in
            let sessions = groups[day] ?? []
            Section(isExpanded: expanded(day)) {
                ForEach(sessions) { session in
                    HistoryRow(session: session)
                        .tag(session.id)
                        .contextMenu {
                            Button("Открыть заново") { store.reopen(session) }
                            Divider()
                            Button("Удалить из истории", role: .destructive) { store.deleteHistory(session) }
                            Button("Стереть всю историю…", role: .destructive) { store.isConfirmingClearHistory = true }
                        }
                }
            } header: {
                HStack {
                    Text(Self.title(for: day))
                    Spacer()
                    Text(String(sessions.count)).foregroundStyle(.tertiary).monospacedDigit()
                }
                .contextMenu {
                    Button("Свернуть всю историю") { setAll(days, expanded: false) }
                    Button("Развернуть всю историю") { setAll(days, expanded: true) }
                }
            }
        }
    }

    private static func key(_ day: Date) -> String {
        day.formatted(.iso8601.year().month().day())
    }

    private func isExpandedByDefault(_ day: Date) -> Bool { Calendar.current.isDateInToday(day) }

    private var overrideList: [String] { overrides.split(separator: ",").map(String.init) }

    private func expanded(_ day: Date) -> Binding<Bool> {
        let key = Self.key(day)
        return Binding {
            if overrideList.contains("+" + key) { return true }
            if overrideList.contains("-" + key) { return false }
            return isExpandedByDefault(day)
        } set: { value in
            set([day], expanded: value)
        }
    }

    private func setAll(_ days: [Date], expanded: Bool) { set(days, expanded: expanded) }

    /// Stores only departures from the default, and forgets days no longer in the history.
    private func set(_ days: [Date], expanded value: Bool) {
        let present = Set(store.history.map { Self.key(Calendar.current.startOfDay(for: $0.startedAt)) })
        var list = overrideList.filter { present.contains(String($0.dropFirst())) }
        for day in days {
            let key = Self.key(day)
            list.removeAll { $0.dropFirst() == key }
            if value != isExpandedByDefault(day) { list.append((value ? "+" : "-") + key) }
        }
        overrides = list.joined(separator: ",")
    }

    static func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "История · сегодня" }
        if calendar.isDateInYesterday(day) { return "Вчера" }
        return Format.day(day)
    }
}

private struct HistoryRow: View {
    let session: HistorySession

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: session.agentLabels.isEmpty ? "clock.arrow.circlepath" : "sparkles")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(session.name).lineLimit(1)
            }
            if let branch = session.gitBranch {
                Label(branch, systemImage: "arrow.triangle.branch")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(Format.historySummary(session))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .font(.callout)
        .padding(.vertical, 2)
    }
}

// MARK: - Center

struct HistoryDetailView: View {
    let session: HistorySession
    @Environment(SessionStore.self) private var store
    @State private var details: HistoryDetails?
    @State private var showsTimeline = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Вид", selection: $showsTimeline) {
                    Text("Вывод").tag(false)
                    Text("Таймлайн").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 0)
                ResumeMenu(session: session, agents: details?.agents ?? [])
                Button("Открыть заново", systemImage: "arrow.uturn.forward") { store.reopen(session) }
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
                    .help("Новая сессия в папке \(Format.abbreviatePath(session.directory))")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minWidth: 0, maxWidth: .infinity)
            Divider()
            Group {
                if let details {
                    if showsTimeline {
                        TimelineView(session: session, details: details)
                    } else if let output = details.output, !output.isEmpty {
                        ReadOnlyTextView(text: output)
                    } else {
                        ContentUnavailableView(
                            "Вывод не сохранён",
                            systemImage: "doc.plaintext",
                            description: Text("Сохранение вывода можно включить в настройках.")
                        )
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: session.id) {
            details = nil
            details = await HistoryDetails.load(session, from: store.recorder.store)
        }
    }
}

/// "Continue" for every agent conversation recorded in the session.
private struct ResumeMenu: View {
    let session: HistorySession
    let agents: [HistoryAgent]
    @Environment(SessionStore.self) private var store

    var body: some View {
        let resumable = agents.filter { $0.label == "Claude Code" }
        if !resumable.isEmpty {
            Menu("Продолжить агента", systemImage: "sparkles") {
                ForEach(resumable, id: \.agentSessionID) { agent in
                    Button(agent.name ?? agent.agentSessionID) {
                        store.reopen(session, command: "claude --resume \(agent.agentSessionID)")
                    }
                }
            }
            .fixedSize()
        }
    }
}

private struct TimelineView: View {
    let session: HistorySession
    let details: HistoryDetails

    struct Item: Identifiable {
        let id: String
        let date: Date
        let symbol: String
        let color: Color
        let title: String
        let detail: String?
    }

    var body: some View {
        List(items) { item in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Format.time(item.date))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .leading)
                Image(systemName: item.symbol)
                    .foregroundStyle(item.color)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(item.symbol == "chevron.right" ? .body.monospaced() : .body)
                        .lineLimit(3)
                        .textSelection(.enabled)
                    if let detail = item.detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .listStyle(.inset)
    }

    private var items: [Item] {
        var items = [Item(id: "start", date: session.startedAt, symbol: "play.circle", color: .green,
                          title: "Сессия открыта", detail: Format.abbreviatePath(session.directory))]
        for command in details.commands {
            var detail: [String] = []
            if let code = command.exitCode { detail.append(code == 0 ? "успешно" : "код \(code)") }
            if let end = command.endedAt { detail.append(Format.duration(end.timeIntervalSince(command.startedAt))) }
            let failed = (command.exitCode ?? 0) != 0
            items.append(Item(id: "c\(command.id)", date: command.startedAt, symbol: "chevron.right",
                              color: failed ? .red : .secondary, title: command.command,
                              detail: detail.isEmpty ? nil : detail.joined(separator: " · ")))
        }
        for agent in details.agents {
            items.append(Item(id: "a" + agent.agentSessionID, date: agent.firstSeen, symbol: "sparkles", color: .purple,
                              title: agent.label + (agent.name.map { ": " + $0 } ?? ""),
                              detail: "\(Format.tokens(agent.usage.total)) токенов"
                                  + (agent.billing == .api ? " · ≈ \(Format.dollars(agent.costUSD))" : "")))
        }
        for (index, event) in details.events.enumerated() {
            let (symbol, color, title): (String, Color, String) = switch event.kind {
            case "attention": ("bell.badge.fill", .orange, "Программа просила внимания")
            case "agent-finished": ("checkmark.circle", .purple, "Агент закончил ход")
            case "git-branch": ("arrow.triangle.branch", .orange, "Ветка git")
            case "budget": ("dollarsign.circle", .red, "Превышен бюджет сессии")
            case "agent-tool": ("hammer", .purple, "Агент: " + (event.detail?.components(separatedBy: ":").first ?? "инструмент"))
            default: ("circle", .secondary, event.kind)
            }
            let detail = event.kind == "agent-tool"
                ? event.detail.map { String($0.drop { $0 != ":" }.dropFirst()).trimmingCharacters(in: .whitespaces) }
                : event.detail
            items.append(Item(id: "e\(index)", date: event.at, symbol: symbol, color: color, title: title, detail: detail))
        }
        if let end = session.endedAt {
            items.append(Item(id: "end", date: end, symbol: "stop.circle", color: .secondary, title: "Сессия закрыта",
                              detail: Format.duration(end.timeIntervalSince(session.startedAt))))
        }
        return items.sorted { $0.date < $1.date }
    }
}

/// Large read-only text with terminal styling; NSTextView scrolls megabytes smoothly.
private struct ReadOnlyTextView: NSViewRepresentable {
    let text: String
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(Preferences.themeID) private var themeID = ThemeLibrary.systemID

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        scrollView.drawsBackground = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let palette = ThemeLibrary.palette(id: themeID, scheme: colorScheme)
        textView.backgroundColor = palette.background.nsColor
        textView.textColor = palette.foreground.nsColor
        scrollView.backgroundColor = palette.background.nsColor
        if textView.string != text {
            textView.string = text
            textView.scrollToEndOfDocument(nil)
        }
    }
}

// MARK: - Right column

struct HistoryInspector: View {
    let session: HistorySession
    @Environment(SessionStore.self) private var store
    @State private var details = HistoryDetails()

    var body: some View {
        Form {
            Section("Сессия") {
                LabeledContent("Папка") {
                    Button(Format.abbreviatePath(session.directory)) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: session.directory)])
                    }
                    .buttonStyle(.link)
                    .lineLimit(1)
                    .truncationMode(.head)
                }
                if let branch = session.gitBranch { LabeledContent("Git", value: branch) }
                LabeledContent("Начало", value: Format.dateTime(session.startedAt))
                if let end = session.endedAt {
                    LabeledContent("Длительность", value: Format.duration(end.timeIntervalSince(session.startedAt)))
                }
                LabeledContent("Команд", value: String(details.commands.count))
            }
            Section("Пики ресурсов") {
                LabeledContent("CPU", value: String(format: "%.0f%%", session.cpuPeak))
                LabeledContent("Память", value: Format.bytes(session.memoryPeak))
                LabeledContent("Процессов", value: String(session.processPeak))
            }
            if !details.agents.isEmpty {
                Section {
                    ForEach(details.agents, id: \.agentSessionID) { agent in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Label(agent.label, systemImage: "sparkles").foregroundStyle(.purple)
                                Spacer()
                                if agent.billing == .api {
                                    Text("≈ " + Format.dollars(agent.costUSD)).fontWeight(.medium)
                                } else {
                                    Text("подписка").foregroundStyle(.secondary)
                                }
                            }
                            if let name = agent.name { Text(name).font(.caption).foregroundStyle(.secondary) }
                            Text("\(Format.tokens(agent.usage.total)) токенов · \(agent.requests) запр. · \(agent.model ?? "?")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .contextMenu {
                            Button("Продолжить разговор") {
                                store.reopen(session, command: "claude --resume \(agent.agentSessionID)")
                            }
                            Button("Копировать ID разговора") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(agent.agentSessionID, forType: .string)
                            }
                        }
                    }
                } header: {
                    Text("Агенты")
                } footer: {
                    if details.agents.contains(where: { $0.billing == .api }) {
                        Text("Всего ≈ \(Format.dollars(session.costUSD)) по API-ценам")
                    }
                }
            }
            if !details.processes.isEmpty {
                Section("Процессы · \(details.processes.count)") {
                    ForEach(details.processes, id: \.identity) { process in
                        HStack {
                            Text(process.name).lineLimit(1).help(process.command)
                            if !process.ports.isEmpty {
                                Text(process.ports.map { ":" + String($0) }.joined(separator: " ")).foregroundStyle(.cyan)
                            }
                            Spacer(minLength: 8)
                            Text(String(format: "%.0f%%", process.cpuPeak)).foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                            Text(Format.bytes(process.memoryPeak)).foregroundStyle(.secondary)
                                .frame(width: 64, alignment: .trailing)
                        }
                        .font(.callout)
                    }
                }
            }
            Section {
                Button("Удалить из истории", role: .destructive) { store.deleteHistory(session) }
            }
        }
        .formStyle(.grouped)
        .monospacedDigit()
        .task(id: session.id) {
            details = await HistoryDetails.load(session, from: store.recorder.store)
        }
    }
}
