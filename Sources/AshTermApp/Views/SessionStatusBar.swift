import AshCore
import SwiftUI

/// One-line summary under the terminal (docs/mockups/31-session.png): status, branch and changed
/// files on the left; the shell and the grid size on the right. CPU, memory and processes live in
/// the inspector.
struct SessionStatusBar: View {
    let session: TerminalSession
    private var summary: SessionSummary { session.summary }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            if let status = session.status {
                StatusBadge(status: status, message: session.attention?.message)
            }
            if let git = summary.git {
                Text(Self.gitText(git))
                    .help(Format.git(git))
            }
            if !session.agentHistory.isEmpty {
                Text(Format.tokens(session.agentUsage.total) + " tok"
                     + (session.billsByAPI ? " · ≈ " + Format.dollars(session.agentCostUSD) : ""))
                    .help(session.billsByAPI ? "Tokens of this session's agents and their cost at API prices"
                                             : "Tokens of this session's agents (subscription: no cost counted)")
            }
            if !summary.ports.isEmpty {
                Text(summary.ports.map { ":" + String($0) }.joined(separator: " "))
                    .help("Open ports")
            }
            Spacer(minLength: DesignTokens.Spacing.xs)
            if let right = Self.shellText(shell: summary.rows.first?.name, size: session.gridSize) {
                Text(right)
                    .layoutPriority(1)
                    .help("Shell and terminal size in columns × rows")
            }
        }
        .font(.system(size: DesignTokens.TextSize.metadata))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, DesignTokens.Spacing.md)
        // Zero minimum width: the content changes every second, and if it could push the
        // column's minimum size, NavigationSplitView re-runs constraints until AppKit aborts.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .leading)
        .clipped()
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// `main · 2 changed files`, with ahead/behind and worktree when they apply.
    static func gitText(_ git: GitStatus) -> String {
        var parts = [git.branch ?? "detached"]
        if git.isLinkedWorktree { parts.append("worktree") }
        if git.ahead > 0 { parts.append("↑\(git.ahead)") }
        if git.behind > 0 { parts.append("↓\(git.behind)") }
        let changed = git.staged + git.modified + git.untracked + git.conflicted
        if changed > 0 { parts.append(Format.count(changed, "changed file", "changed files")) }
        return parts.joined(separator: " · ")
    }

    /// `zsh · 87 × 29`.
    static func shellText(shell: String?, size: TerminalSession.GridSize?) -> String? {
        let parts = [shell, size.map { "\($0.columns) × \($0.rows)" }].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
