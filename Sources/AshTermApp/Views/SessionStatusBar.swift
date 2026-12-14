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
                Label(Format.count(summary.agents.count, "agent", "agents"), systemImage: "sparkles")
                    .foregroundStyle(.purple)
            }
            Label(Format.count(summary.processCount, "process", "processes"),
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
                    .help(session.billsByAPI ? "Tokens of this session's agents and their cost at API prices"
                                             : "Tokens of this session's agents (subscription: no cost counted)")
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
