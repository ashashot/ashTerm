import AppKit
import AshCore
import Charts
import SwiftUI

/// Right column: everything about the selected session.
struct SessionInspector: View {
    let session: TerminalSession
    @Environment(SessionStore.self) private var store
    @State private var collapsed: Set<Int32> = []

    var body: some View {
        let summary = session.summary
        Form {
            Section("Сессия") {
                let label = store.label(for: session)
                if let detail = label.detail {
                    LabeledContent("Agent") {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(label.title).fontWeight(.medium)
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                    }
                }
                LabeledContent("Папка") {
                    Button(Format.abbreviatePath(summary.workingDirectory ?? session.workingDirectory)) {
                        revealInFinder(summary.workingDirectory ?? session.workingDirectory)
                    }
                    .buttonStyle(.link)
                    .lineLimit(1)
                    .truncationMode(.head)
                }
                if let git = summary.git {
                    LabeledContent("Git") {
                        Text(Format.git(git))
                            .foregroundStyle(git.isDirty ? Color.orange : Color.primary)
                    }
                }
                LabeledContent("Работает") {
                    Text(session.startedAt, style: .relative)
                }
            }

            Section("Ресурсы") {
                ResourceRow(
                    title: "CPU",
                    value: String(format: "%.1f%%", summary.cpuPercent),
                    peak: session.history.map(\.cpuPercent).max().map { String(format: "пик %.0f%%", $0) },
                    values: session.history.map(\.cpuPercent),
                    floor: 100
                )
                ResourceRow(
                    title: "Память",
                    value: Format.bytes(summary.footprintBytes),
                    peak: session.history.map(\.footprintBytes).max().map { "пик " + Format.bytes($0) },
                    values: session.history.map { Double($0.footprintBytes) },
                    floor: 64 * 1024 * 1024
                )
                if !summary.ports.isEmpty {
                    LabeledContent("Порты") {
                        HStack {
                            ForEach(summary.ports, id: \.self) { port in
                                Link(":" + String(port), destination: URL(string: "http://localhost:\(port)")!)
                            }
                        }
                    }
                }
            }

            if !session.agentHistory.isEmpty || !summary.agents.isEmpty {
                Section {
                    if let attention = session.attention {
                        Label(attention.message ?? "Программа ждёт вашего ответа", systemImage: "bell.badge.fill")
                            .foregroundStyle(.orange)
                    }
                    ForEach(agentsForDisplay(summary)) { agent in
                        AgentCard(agent: agent, isRunning: summary.agentInfos.contains { $0.id == agent.id })
                    }
                    // Agents we could not read (another vendor, or no session file yet).
                    ForEach(summary.agents.filter { $0.agent == nil }) { row in
                        LabeledContent(row.title, value: Format.usage(row))
                    }
                } header: {
                    Text("Агенты")
                } footer: {
                    if session.agentHistory.count > 1 {
                        Text("Всего за сессию: \(Format.tokens(session.agentUsage.total)) токенов · ≈ \(Format.dollars(session.agentCostUSD))")
                    }
                }
            }

            let actions = agentsForDisplay(summary).flatMap(\.actions).sorted { $0.startedAt > $1.startedAt }
            if !actions.isEmpty {
                Section {
                    ForEach(actions.prefix(15)) { action in
                        AgentActionRow(action: action)
                    }
                } header: {
                    Text("Действия агента · \(agentsForDisplay(summary).reduce(0) { $0 + $1.toolCounts.values.reduce(0, +) })")
                } footer: {
                    Text(toolBreakdown(agentsForDisplay(summary)))
                }
            }

            let finished = session.spawned.filter { $0.exitedAt != nil }.reversed().prefix(12)
            if !finished.isEmpty {
                Section("Недавно завершённые") {
                    ForEach(Array(finished)) { process in
                        SpawnedProcessRow(process: process)
                    }
                }
            }

            if let git = summary.git, !git.changes.isEmpty {
                Section {
                    ForEach(git.changes.prefix(30), id: \.self) { change in
                        ChangedFileRow(change: change, root: git.repositoryRoot)
                    }
                } header: {
                    Text("Изменённые файлы · \(git.staged + git.modified + git.untracked + git.conflicted)")
                } footer: {
                    if git.changes.count > 30 {
                        Text("Показаны первые 30.")
                    }
                }
            }

            Section {
                ForEach(visibleRows(summary.rows), id: \.row.id) { item in
                    ProcessTreeRow(
                        row: item.row,
                        hasChildren: item.hasChildren,
                        isCollapsed: collapsed.contains(item.row.id),
                        toggle: { toggle(item.row.id) },
                        branch: branch(of: item.row, in: summary.rows)
                    )
                }
            } header: {
                Text("Процессы · \(summary.processCount)")
            } footer: {
                HStack {
                    Spacer()
                    Button("Завершить всё", role: .destructive) {
                        store.requestStopJobs(session)
                    }
                    .disabled(summary.jobs.isEmpty)
                    .help("Завершить все процессы сессии, кроме shell")
                }
            }

            Section {
                LabeledContent("SID", value: session.id)
                if let pid = session.shellPID { LabeledContent("PID shell", value: String(pid)) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
        .formStyle(.grouped)
        .monospacedDigit()
    }

    /// "Bash 12 · Read 8 · Edit 3"
    private func toolBreakdown(_ agents: [AgentInfo]) -> String {
        var counts: [String: Int] = [:]
        for agent in agents { counts.merge(agent.toolCounts, uniquingKeysWith: +) }
        return counts.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: " · ")
    }

    /// Running agents first, then ones that already exited in this session.
    private func agentsForDisplay(_ summary: SessionSummary) -> [AgentInfo] {
        let live = summary.agentInfos
        let finished = session.agentHistory.values
            .filter { agent in !live.contains { $0.id == agent.id } }
            .sorted { $0.requestCount > $1.requestCount }
        return live + finished
    }

    // MARK: Tree

    private struct VisibleRow {
        let row: SessionSummary.Row
        let hasChildren: Bool
    }

    /// Rows are depth-first, so a collapsed row hides the following rows that are deeper.
    private func visibleRows(_ rows: [SessionSummary.Row]) -> [VisibleRow] {
        var result: [VisibleRow] = []
        var hiddenBelowDepth: Int?
        for (index, row) in rows.enumerated() {
            if let depth = hiddenBelowDepth {
                if row.depth > depth { continue }
                hiddenBelowDepth = nil
            }
            let hasChildren = index + 1 < rows.count && rows[index + 1].depth > row.depth
            result.append(VisibleRow(row: row, hasChildren: hasChildren))
            if hasChildren, collapsed.contains(row.id) { hiddenBelowDepth = row.depth }
        }
        return result
    }

    /// The row and all of its descendants.
    private func branch(of row: SessionSummary.Row, in rows: [SessionSummary.Row]) -> [ProcessIdentity] {
        guard let start = rows.firstIndex(where: { $0.id == row.id }) else { return [row.identity] }
        var result = [row.identity]
        for next in rows[(start + 1)...] {
            guard next.depth > row.depth else { break }
            result.append(next.identity)
        }
        return result
    }

    private func toggle(_ pid: Int32) {
        if collapsed.contains(pid) { collapsed.remove(pid) } else { collapsed.insert(pid) }
    }

    private func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

private struct ResourceRow: View {
    let title: String
    let value: String
    let peak: String?
    let values: [Double]
    /// Minimum top of the y-scale, so idle noise does not look like a spike.
    let floor: Double

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.secondary)
                Text(value).font(.title3.weight(.medium))
                if let peak {
                    Text(peak).font(.caption).foregroundStyle(.tertiary)
                }
            }
            .frame(minWidth: 90, alignment: .leading)
            Sparkline(values: values, floor: floor)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("\(title) за последние 2 минуты")
        }
        .padding(.vertical, 2)
    }
}

/// Session total over the last two minutes. Fixed x-domain so the line fills in from the
/// left as samples arrive instead of stretching.
private struct Sparkline: View {
    let values: [Double]
    let floor: Double

    var body: some View {
        let offset = TerminalSession.historyCapacity - values.count
        Chart(Array(values.enumerated()), id: \.offset) { item in
            AreaMark(
                x: .value("Время", item.offset + offset),
                y: .value("Значение", item.element)
            )
            .foregroundStyle(Color.accentColor.opacity(0.12))
            .interpolationMethod(.monotone)
            LineMark(
                x: .value("Время", item.offset + offset),
                y: .value("Значение", item.element)
            )
            .foregroundStyle(Color.accentColor)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)
        }
        .chartXScale(domain: 0...(TerminalSession.historyCapacity - 1))
        .chartYScale(domain: 0...max(values.max() ?? 0, floor))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 40)
    }
}

private struct ProcessTreeRow: View {
    let row: SessionSummary.Row
    let hasChildren: Bool
    let isCollapsed: Bool
    let toggle: () -> Void
    let branch: [ProcessIdentity]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Group {
                if hasChildren {
                    Button(action: toggle) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear
                }
            }
            .frame(width: 12)
            .padding(.leading, CGFloat(row.depth) * 12)

            Text(row.title)
                .fontWeight(row.kind == .agent ? .semibold : .regular)
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.middle)
            if !row.ports.isEmpty {
                Text(row.ports.map { ":" + String($0) }.joined(separator: " "))
                    .foregroundStyle(.cyan)
            }
            Spacer(minLength: 8)
            Text(row.cpuPercent.map { String(format: "%.0f%%", $0) } ?? "–")
                .frame(width: 40, alignment: .trailing)
                .foregroundStyle(.secondary)
            Text(row.footprintBytes.map(Format.bytes) ?? "–")
                .frame(width: 64, alignment: .trailing)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .help("PID \(row.identity.pid)\n\(row.commandLine)")
        .contextMenu { menu }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Прервать (SIGINT)") { ProcessSignaler.send(SIGINT, to: row.identity) }
        Button("Завершить (SIGTERM)") { ProcessSignaler.send(SIGTERM, to: row.identity) }
        Button("Убить (SIGKILL)") { ProcessSignaler.send(SIGKILL, to: row.identity) }
        if branch.count > 1 {
            Button("Завершить ветку (\(branch.count))") {
                let branch = branch
                Task { await ProcessSignaler.terminate(branch) }
            }
        }
        Divider()
        ForEach(row.ports, id: \.self) { port in
            Button("Открыть localhost:" + String(port)) {
                NSWorkspace.shared.open(URL(string: "http://localhost:\(port)")!)
            }
        }
        if let directory = row.workingDirectory {
            Button("Показать папку в Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: directory)])
            }
        }
        Button("Копировать PID") { copy(String(row.identity.pid)) }
        Button("Копировать команду") { copy(row.commandLine) }
    }

    private var color: Color {
        switch row.kind {
        case .agent: .purple
        case .mcpServer: .blue
        case .devServer: .cyan
        default: .primary
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct AgentCard: View {
    let agent: AgentInfo
    let isRunning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(agent.label, systemImage: "sparkles")
                    .fontWeight(.semibold)
                    .foregroundStyle(.purple)
                Spacer()
                Text(activityTitle)
                    .font(.caption)
                    .foregroundStyle(activityColor)
            }
            if let name = agent.name {
                Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let fraction = agent.contextFraction {
                HStack {
                    Text("Контекст")
                    Spacer()
                    Text("\(Format.tokens(agent.contextTokens)) · \(Int(fraction * 100))%")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                // A bare ProgressView: labelled ones and Grid made the inspector column's
                // minimum size oscillate and crash AppKit's constraint pass.
                ProgressView(value: fraction)
                    .tint(fraction > 0.8 ? .orange : .accentColor)
            }
            Text("Вход \(Format.tokens(agent.usage.input + agent.usage.cacheWrite)) · выход \(Format.tokens(agent.usage.output)) · из кеша \(Format.tokens(agent.usage.cacheRead))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            HStack {
                Text("\(agent.model ?? "модель неизвестна") · \(agent.requestCount) запр.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if agent.billing == .api {
                    Text("≈ " + Format.dollars(agent.costUSD))
                        .fontWeight(.medium)
                        .help("Стоимость по ценам Claude API")
                } else if agent.billing == .local {
                    Text("локально")
                        .foregroundStyle(.secondary)
                        .help("Модель работает на этом компьютере: оплаты за токены нет")
                } else {
                    Text("подписка")
                        .foregroundStyle(.secondary)
                        .help("Claude Code работает по подписке: стоимость за токены не считается")
                }
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Копировать ID разговора") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(agent.agentSessionID, forType: .string)
            }
            Button("Копировать команду продолжения") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("claude --resume \(agent.agentSessionID)", forType: .string)
            }
        }
    }

    private var activityTitle: String {
        guard isRunning else { return "завершён" }
        switch agent.activity {
        case .working: return "работает"
        case .waitingForInput: return "ждёт задания"
        case .other(let status): return status
        case .unknown: return "—"
        }
    }

    private var activityColor: Color {
        guard isRunning else { return .secondary }
        switch agent.activity {
        case .working: return .green
        case .waitingForInput: return .purple
        default: return .secondary
        }
    }
}

private struct ChangedFileRow: View {
    let change: GitChange
    let root: String

    var body: some View {
        let url = URL(fileURLWithPath: root).appendingPathComponent(change.path)
        HStack(spacing: 6) {
            Text(letter)
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(color)
                .frame(width: 14)
            Text(change.path)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            if change.staged {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .help("Добавлен в индекс (git add)")
            }
        }
        .font(.callout)
        .help(change.path)
        .contextMenu {
            Button("Открыть") { NSWorkspace.shared.open(url) }
            Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Копировать путь") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
        }
    }

    private var letter: String {
        switch change.kind {
        case .added: "A"
        case .modified: "M"
        case .deleted: "D"
        case .renamed: "R"
        case .untracked: "?"
        case .conflicted: "U"
        }
    }

    private var color: Color {
        switch change.kind {
        case .added, .untracked: .green
        case .modified, .renamed: .orange
        case .deleted, .conflicted: .red
        }
    }
}

private struct AgentActionRow: View {
    let action: AgentAction

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(action.failed == true ? Color.red : Color.purple)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.summary.isEmpty ? action.tool : action.summary)
                    .font(action.tool == "Bash" ? .callout.monospaced() : .callout)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(action.failed == true ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
        }
        .help(tooltip)
        .contextMenu {
            Button("Копировать") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(action.summary, forType: .string)
            }
            if let output = action.outputPreview {
                Button("Копировать вывод") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(output, forType: .string)
                }
            }
        }
    }

    private var caption: String {
        var parts = [action.tool, Format.time(action.startedAt)]
        if let duration = action.duration {
            parts.append(duration < 1 ? String(format: "%.0f мс", duration * 1000) : Format.duration(duration))
        } else {
            parts.append("выполняется…")
        }
        if action.failed == true { parts.append("ошибка") }
        if let detail = action.detail { parts.append(detail) }
        return parts.joined(separator: " · ")
    }

    private var tooltip: String {
        var text = action.summary
        if let output = action.outputPreview { text += "\n\n→ " + output }
        return text
    }

    private var symbol: String {
        switch action.tool {
        case "Bash": "terminal"
        case "Read": "doc.text"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "pencil"
        case "Grep", "Glob": "magnifyingglass"
        case "WebFetch", "WebSearch": "globe"
        case "Task", "Agent": "person.2"
        case "TodoWrite": "checklist"
        default: "hammer"
        }
    }
}

private struct SpawnedProcessRow: View {
    let process: SpawnedProcess

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(shortCommand)
                .font(.callout.monospaced())
                .lineLimit(2)
                .truncationMode(.middle)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .help(process.command)
        .contextMenu {
            Button("Копировать команду") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(process.command, forType: .string)
            }
        }
    }

    /// `/opt/…/Python.app/Contents/MacOS/Python -c …` → `Python -c …`
    private var shortCommand: String {
        guard let first = process.command.split(separator: " ").first, first.hasPrefix("/") else { return process.command }
        return (String(first) as NSString).lastPathComponent + process.command.dropFirst(first.count)
    }

    private var caption: String {
        var parts = ["PID \(process.identity.pid)", Format.time(process.identity.startTime)]
        if let duration = process.duration {
            parts.append(duration < 1 ? String(format: "%.0f мс", duration * 1000) : Format.duration(duration))
        }
        return parts.joined(separator: " · ")
    }
}
