import AshCore
import SwiftUI

/// Right column. For now a read-only overview; actions and the full tree come in 0.3.
struct SessionInspector: View {
    let session: TerminalSession

    var body: some View {
        let summary = session.summary
        Form {
            Section("Сессия") {
                LabeledContent("Папка", value: Format.abbreviatePath(summary.workingDirectory ?? session.workingDirectory))
                if let git = summary.git {
                    LabeledContent("Git") {
                        Text(gitDescription(git))
                            .foregroundStyle(git.isDirty ? Color.orange : Color.primary)
                    }
                }
                LabeledContent("Запущена") {
                    Text(session.startedAt, style: .relative)
                }
                if let pid = session.shellPID {
                    LabeledContent("Shell PID", value: String(pid))
                }
                LabeledContent("SID") {
                    Text(session.id).textSelection(.enabled).font(.caption.monospaced())
                }
            }

            Section("Ресурсы") {
                LabeledContent("CPU", value: String(format: "%.1f%%", summary.cpuPercent))
                LabeledContent("Память", value: Format.bytes(summary.footprintBytes))
                LabeledContent("Процессы", value: String(summary.processCount))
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

            Section("Процессы") {
                ForEach(summary.rows) { row in
                    ProcessRowView(row: row)
                }
            }
        }
        .formStyle(.grouped)
        .monospacedDigit()
    }

    private func gitDescription(_ git: GitStatus) -> String {
        var parts = [git.branch ?? "detached"]
        if git.isLinkedWorktree { parts.append("worktree") }
        if git.ahead > 0 { parts.append("↑\(git.ahead)") }
        if git.behind > 0 { parts.append("↓\(git.behind)") }
        let changed = git.staged + git.modified + git.untracked + git.conflicted
        if changed > 0 { parts.append("\(changed) изм.") }
        return parts.joined(separator: " ")
    }
}

private struct ProcessRowView: View {
    let row: SessionSummary.Row

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.label ?? row.name)
                .fontWeight(row.kind == .agent ? .semibold : .regular)
                .foregroundStyle(color)
                .lineLimit(1)
                .padding(.leading, CGFloat(row.depth) * 12)
                .help(row.commandLine)
            if !row.ports.isEmpty {
                Text(row.ports.map { ":\($0)" }.joined(separator: " "))
                    .foregroundStyle(.cyan)
            }
            Spacer(minLength: 8)
            Text(row.cpuPercent.map { String(format: "%.0f%%", $0) } ?? "–")
                .frame(width: 40, alignment: .trailing)
            Text(row.footprintBytes.map(Format.bytes) ?? "–")
                .frame(width: 64, alignment: .trailing)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private var color: Color {
        switch row.kind {
        case .agent: .purple
        case .mcpServer: .blue
        case .devServer: .cyan
        default: .primary
        }
    }
}
