import SwiftUI

/// One-line summary under the terminal.
struct SessionStatusBar: View {
    let summary: SessionSummary

    var body: some View {
        HStack(spacing: 14) {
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
        .frame(height: 26)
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
