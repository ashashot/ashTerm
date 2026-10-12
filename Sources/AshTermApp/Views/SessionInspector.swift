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

            if !summary.agents.isEmpty {
                Section("Агенты") {
                    ForEach(summary.agents) { agent in
                        LabeledContent {
                            Text(Format.usage(agent))
                                .monospacedDigit()
                        } label: {
                            Label(agent.title, systemImage: "sparkles")
                                .foregroundStyle(.purple)
                        }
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
