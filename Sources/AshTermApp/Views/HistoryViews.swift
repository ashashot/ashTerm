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
                            Button("Reopen") { store.reopen(session) }
                            Divider()
                            Button("Delete from History", role: .destructive) { store.deleteHistory(session) }
                            Button("Clear All History…", role: .destructive) { store.isConfirmingClearHistory = true }
                        }
                }
            } header: {
                HStack {
                    Text(Self.title(for: day))
                    Spacer()
                    Text(String(sessions.count)).foregroundStyle(.tertiary).monospacedDigit()
                }
                .contextMenu {
                    Button("Collapse All History") { setAll(days, expanded: false) }
                    Button("Expand All History") { setAll(days, expanded: true) }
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
        if calendar.isDateInToday(day) { return "History · today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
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
    @AppStorage("historyShowsTimeline") private var showsTimeline = false

    var body: some View {
        Group {
            if let details {
                if showsTimeline {
                    TimelineView(session: session, details: details)
                } else if let output = details.output, !output.isEmpty {
                    ReadOnlyTextView(text: output)
                } else {
                    ContentUnavailableView {
                        Label("No saved output", systemImage: "doc.plaintext")
                    } description: {
                        Text("Output of this session was not saved. Saving can be turned on in Settings → History.")
                    } actions: {
                        Button("Show Timeline") { showsTimeline = true }
                        SettingsLink { Text("Open Settings…") }
                    }
                }
            } else {
                ProgressView("Loading the session…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        // The toolbar of docs/mockups/05-timeline.png: the two views in the middle, Reopen trailing.
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $showsTimeline) {
                    Text("Output").tag(false)
                    Text("Timeline").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            ToolbarItem { ResumeMenu(session: session, agents: details?.agents ?? []) }
            ToolbarItem {
                Button("Reopen", systemImage: "arrow.uturn.forward") { store.reopen(session) }
                    .labelStyle(.titleOnly)
                    .help("New session in \(Format.abbreviatePath(session.directory))")
            }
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
            Menu("Resume Agent", systemImage: "sparkles") {
                ForEach(resumable, id: \.agentSessionID) { agent in
                    Button(agent.name ?? agent.agentSessionID) {
                        store.reopen(session, resuming: agent.agentSessionID)
                    }
                }
            }
            .help("Continue an agent conversation of this session in a new one")
        }
    }
}

/// What happened in the session, oldest first, as in docs/mockups/05-timeline.png: a symbol tile
/// per event on a thread, title and detail, the time on the right.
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
        var monospaced = false
    }

    var body: some View {
        let items = self.items
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text(session.name)
                        .font(.system(size: DesignTokens.TextSize.page, weight: .semibold))
                        .lineLimit(1)
                    Text(period)
                        .font(.system(size: DesignTokens.TextSize.body))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, DesignTokens.Spacing.lg)
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    row(item, last: index == items.count - 1)
                }
            }
            .padding(DesignTokens.Spacing.lg)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ item: Item, last: Bool) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.md) {
            VStack(spacing: 0) {
                Image(systemName: item.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(item.color)
                    .frame(width: 36, height: 36)
                    .background(item.color.opacity(0.14), in: .rect(cornerRadius: DesignTokens.Radius.card))
                    .accessibilityHidden(true)
                if !last {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(width: 1)
                        .frame(minHeight: DesignTokens.Spacing.lg, maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(item.monospaced ? .system(size: DesignTokens.TextSize.body).monospaced()
                                          : .system(size: DesignTokens.TextSize.emphasizedRow, weight: .semibold))
                    .lineLimit(3)
                    .textSelection(.enabled)
                if let detail = item.detail {
                    Text(detail)
                        .font(.system(size: DesignTokens.TextSize.body))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(.top, DesignTokens.Spacing.xs)
            .padding(.bottom, last ? 0 : DesignTokens.Spacing.md)
            Spacer(minLength: DesignTokens.Spacing.sm)
            Text(Format.time(item.date))
                .font(.system(size: DesignTokens.TextSize.metadata).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.top, DesignTokens.Spacing.xs)
        }
        .accessibilityElement(children: .combine)
    }

    /// `Today · 9:10 AM – 9:42 AM`.
    private var period: String {
        let day = Calendar.current.isDateInToday(session.startedAt) ? "Today"
            : Calendar.current.isDateInYesterday(session.startedAt) ? "Yesterday"
            : session.startedAt.formatted(date: .abbreviated, time: .omitted)
        let start = session.startedAt.formatted(date: .omitted, time: .shortened)
        guard let end = session.endedAt else { return "\(day) · \(start)" }
        return "\(day) · \(start) – \(end.formatted(date: .omitted, time: .shortened))"
    }

    private var items: [Item] {
        var items = [Item(id: "start", date: session.startedAt, symbol: "apple.terminal", color: .accentColor,
                          title: "Session started", detail: Format.abbreviatePath(session.directory))]
        for command in details.commands {
            var detail: [String] = []
            if let code = command.exitCode { detail.append(code == 0 ? "Succeeded" : "Exit code \(code)") }
            if let end = command.endedAt { detail.append(Format.duration(end.timeIntervalSince(command.startedAt))) }
            let failed = (command.exitCode ?? 0) != 0
            items.append(Item(id: "c\(command.id)", date: command.startedAt, symbol: "chevron.right",
                              color: failed ? DesignTokens.danger : .accentColor, title: command.command,
                              detail: detail.isEmpty ? nil : detail.joined(separator: " · "), monospaced: true))
        }
        for agent in details.agents {
            items.append(Item(id: "a" + agent.agentSessionID, date: agent.firstSeen, symbol: "sparkles", color: .accentColor,
                              title: agent.label + " launched",
                              detail: ([agent.name, agent.model, "\(Format.tokens(agent.usage.total)) tokens"]
                                  + (agent.billing == .api ? ["≈ " + Format.dollars(agent.costUSD)] : []))
                                  .compactMap(\.self).joined(separator: " · ")))
        }
        for (index, event) in details.events.enumerated() {
            let (symbol, color, title): (String, Color, String) = switch event.kind {
            case "attention": ("exclamationmark.circle.fill", DesignTokens.Status.attention, "A program asked for attention")
            case "agent-finished": ("checkmark.circle", DesignTokens.Status.working, "The agent finished its turn")
            case "git-branch": ("arrow.triangle.branch", .accentColor, "Git branch")
            case "budget": ("dollarsign.circle", DesignTokens.danger, "Session budget exceeded")
            case "agent-tool": ("hammer", .accentColor, "Agent: " + (event.detail?.components(separatedBy: ":").first ?? "tool"))
            default: ("circle", .secondary, event.kind)
            }
            let detail = event.kind == "agent-tool"
                ? event.detail.map { String($0.drop { $0 != ":" }.dropFirst()).trimmingCharacters(in: .whitespaces) }
                : event.detail
            items.append(Item(id: "e\(index)", date: event.at, symbol: symbol, color: color, title: title, detail: detail))
        }
        if let end = session.endedAt {
            items.append(Item(id: "end", date: end, symbol: "stop.circle", color: .secondary, title: "Session closed",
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
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        // The terminal inset of 2.0: 16 pt on every side.
        textView.textContainerInset = NSSize(width: 16, height: 16)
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

/// The right column of a closed session (docs/mockups/05-timeline.png): where and how long,
/// resource peaks, each agent with its tokens and resume, and deletion at the bottom.
struct HistoryInspector: View {
    let session: HistorySession
    @Environment(SessionStore.self) private var store
    @State private var details = HistoryDetails()
    @State private var confirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                    DetailRow("Folder") {
                        Button(URL(fileURLWithPath: session.directory).lastPathComponent) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: session.directory)])
                        }
                        .buttonStyle(.link)
                        .lineLimit(1)
                        .help("\(Format.abbreviatePath(session.directory)) · Show in Finder")
                    }
                    if let branch = session.gitBranch { DetailRow("Git") { Text(branch).lineLimit(1) } }
                    DetailRow("Started") { Text(Format.dateTime(session.startedAt)) }
                    if let end = session.endedAt {
                        DetailRow("Duration") { Text(Format.duration(end.timeIntervalSince(session.startedAt))) }
                    }
                    DetailRow("Commands") { Text(String(details.commands.count)) }
                    Divider()
                    section("Resource peaks")
                    DetailRow("CPU") { Text(String(format: "%.0f%%", session.cpuPeak)) }
                    DetailRow("Memory") { Text(Format.bytes(session.memoryPeak)) }
                    DetailRow("Processes") { Text(String(session.processPeak)) }
                    ForEach(details.agents, id: \.agentSessionID) { agent in
                        Divider()
                        agentSection(agent)
                    }
                    // API money and subscription tokens stay separate: a subscription has no
                    // per-token bill, and its tokens are never added to an API total.
                    if details.agents.contains(where: { $0.billing == .api }) {
                        Text("API total ≈ \(Format.dollars(session.costUSD))")
                            .font(.system(size: DesignTokens.TextSize.metadata))
                            .foregroundStyle(.secondary)
                    }
                    let subscriptionTokens = details.agents.filter { $0.billing == .subscription }
                        .reduce(0) { $0 + $1.usage.total }
                    if subscriptionTokens > 0 {
                        Text("Subscription total \(subscriptionTokens.formatted()) tokens")
                            .font(.system(size: DesignTokens.TextSize.metadata))
                            .foregroundStyle(.secondary)
                    }
                    if !details.processes.isEmpty {
                        Divider()
                        section("Processes · \(details.processes.count)")
                        ForEach(details.processes, id: \.identity) { process in
                            HStack {
                                Text(process.name).lineLimit(1).help(process.command)
                                if !process.ports.isEmpty {
                                    Text(process.ports.map { ":" + String($0) }.joined(separator: " ")).foregroundStyle(.cyan)
                                }
                                Spacer(minLength: DesignTokens.Spacing.xs)
                                Text(String(format: "%.0f%%", process.cpuPeak)).foregroundStyle(.secondary)
                                    .frame(width: 44, alignment: .trailing)
                                Text(Format.bytes(process.memoryPeak)).foregroundStyle(.secondary)
                                    .frame(width: 64, alignment: .trailing)
                            }
                            .font(.system(size: DesignTokens.TextSize.metadata))
                        }
                    }
                }
                .padding(DesignTokens.Spacing.lg)
            }
            Divider()
            Button(role: .destructive) { confirmingDelete = true } label: {
                HStack {
                    Text("Delete from history…").foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "trash").foregroundStyle(DesignTokens.danger)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.system(size: DesignTokens.TextSize.body))
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .padding(.vertical, DesignTokens.Spacing.md)
            .help("Delete this session with its commands and saved output")
        }
        .monospacedDigit()
        .confirmationDialog("Delete “\(session.name)” from history?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { store.deleteHistory(session) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its commands, agent actions and saved output will be deleted. This cannot be undone.")
        }
        .task(id: session.id) {
            details = await HistoryDetails.load(session, from: store.recorder.store)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    /// The task the agent worked on, read from its project's task store; the projects that still
    /// have the agent come first, but a removed agent does not hide its task. Nil when the task
    /// is gone: a missing task never reads as zero attempts.
    private func boundTask(_ agent: HistoryAgent) -> ProjectTask? {
        guard let roomAgentID = agent.roomAgentID, let taskID = agent.taskID else { return nil }
        func hasAgent(_ roster: Roster) -> Bool { roster.agents.contains { $0.id == roomAgentID } }
        let projects = store.rooms.filter { hasAgent($0.value) }.map(\.key)
            + store.rooms.filter { !hasAgent($0.value) }.map(\.key)
        for project in projects {
            if let task = (try? store.projectTasks(project))?.first(where: { $0.id == taskID }) { return task }
        }
        return nil
    }

    @ViewBuilder private func agentSection(_ agent: HistoryAgent) -> some View {
        section(agent.label)
        if let name = agent.name {
            Text(name).font(.system(size: DesignTokens.TextSize.metadata)).foregroundStyle(.secondary).lineLimit(2)
        }
        DetailRow("Tokens") { Text(agent.usage.total.formatted()) }
        DetailRow("Requests") { Text(String(agent.requests)) }
        if let model = agent.model { DetailRow("Model") { Text(model).lineLimit(1) } }
        DetailRow(agent.billing == .api ? "At API prices" : "Billing") {
            Text(agent.billing == .api ? "≈ " + Format.dollars(agent.costUSD) : "Subscription")
        }
        DetailRow("Cache") {
            Text("read \(agent.usage.cacheRead.formatted()) · written \(agent.usage.cacheWrite.formatted())")
        }
        DetailRow("Reasoning") {
            Text(agent.reasoningTokens.map { $0.formatted() + " tokens" } ?? "not available")
        }
        if agent.roomAgentID != nil {
            // A room agent: what it worked on. Missing values say so instead of pretending they
            // are zero; the instructions size and an ambiguous task binding are estimates. The
            // task's status, attempts and result come from the task store, and a task that is
            // gone reads as not available, never as zero attempts.
            let task = boundTask(agent)
            DetailRow("Agent ID") { Text(agent.roomAgentID ?? "not available") }
            DetailRow("Role ID") { Text(agent.roleID ?? "not available") }
            DetailRow("Task") {
                if let taskID = agent.taskID {
                    Text(agent.taskBindingEstimated == true ? "\(taskID) (estimate)" : taskID)
                } else {
                    Text("not available")
                }
            }
            DetailRow("Parent task") { Text(agent.parentTaskID ?? "not available") }
            DetailRow("Task status") { Text(task?.status.localizedLabel ?? InterfaceLanguage.current.text("not available")) }
            DetailRow("Attempts") { Text(task.map { String($0.attempts) } ?? "not available") }
            DetailRow("Result") {
                if let result = task?.result?.trimmingCharacters(in: .whitespacesAndNewlines), !result.isEmpty {
                    Text(result)
                        .lineLimit(10)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                        .help(result)
                } else {
                    Text("not available")
                }
            }
            DetailRow("Instructions") {
                Text(agent.instructionsTokens.map { "≈ " + $0.formatted() + " tokens (estimate)" } ?? "not available")
            }
        }
        // Only Claude Code conversations can be resumed from here.
        if agent.label == "Claude Code" {
            Button {
                store.reopen(session, resuming: agent.agentSessionID)
            } label: {
                Text("Resume conversation").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .contextMenu {
                Button("Copy Conversation ID") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(agent.agentSessionID, forType: .string)
                }
            }
        }
    }
}
