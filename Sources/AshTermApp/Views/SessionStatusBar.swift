import SwiftUI

/// One-line summary under the terminal.
struct SessionStatusBar: View {
    let session: TerminalSession
    private var summary: SessionSummary { session.summary }

    var body: some View {
        HStack(spacing: 14) {
            if let status = session.status {
                StatusBadge(status: status, message: session.attention?.message)
            }
            if !summary.agents.isEmpty {
                Label(Format.count(summary.agents.count, "агент", "агента", "агентов"), systemImage: "sparkles")
                    .foregroundStyle(.purple)
            }
            Label(Format.count(summary.processCount, "процесс", "процесса", "процессов"),
                  systemImage: "square.stack.3d.up")
            Label(String(format: "%.0f%%", summary.cpuPercent), systemImage: "cpu")
            Label(Format.bytes(summary.footprintBytes), systemImage: "memorychip")
            if let git = summary.git {
                Label(Format.git(git), systemImage: "arrow.triangle.branch")
                    .foregroundStyle(git.isDirty ? Color.orange : Color.secondary)
            }
            if !session.agentHistory.isEmpty {
                Label(Format.tokens(session.agentUsage.total) + " tok"
                      + (session.billsByAPI ? " · ≈ " + Format.dollars(session.agentCostUSD) : ""),
                      systemImage: session.billsByAPI ? "dollarsign.circle" : "number.circle")
                    .help(session.billsByAPI ? "Токены агентов этой сессии и их стоимость по API-ценам"
                                             : "Токены агентов этой сессии (подписка: стоимость не считается)")
            }
            if !summary.ports.isEmpty {
                Label(summary.ports.map { ":" + String($0) }.joined(separator: " "), systemImage: "network")
                    .foregroundStyle(.cyan)
            }
            Spacer(minLength: 0)
        }
        .labelStyle(StatusLabelStyle())
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        // Zero minimum width: the content changes every second, and if it could push the
        // column's minimum size, NavigationSplitView re-runs constraints until AppKit aborts.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 26, maxHeight: 26, alignment: .leading)
        .clipped()
        .background(.bar)
    }
}

private struct StatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
