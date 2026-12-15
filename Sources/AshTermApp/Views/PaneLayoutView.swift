import SwiftUI

/// The center of the window for one tab: a single terminal or a tree of split panes.
struct PaneLayoutView: View {
    let tabID: String
    @Environment(SessionStore.self) private var store

    var body: some View {
        if let layout = store.layouts[tabID], case .split = layout {
            SplitNodeView(node: layout)
        } else if let session = store.sessions.first(where: { $0.id == tabID }) {
            TerminalHost(session: session).id(session.id)
                .overlay(alignment: .top) { PausedBanner(session: session) }
        }
    }
}

private struct SplitNodeView: View {
    let node: SplitNode
    @Environment(SessionStore.self) private var store

    var body: some View {
        switch node {
        case .pane(let id):
            if let session = store.sessions.first(where: { $0.id == id }) {
                let isFocused = store.selectedID == id
                TerminalHost(session: session, isFocused: isFocused)
                    .id(session.id)
                    .overlay(alignment: .top) { PausedBanner(session: session) }
                    // Equal ideal sizes make a new split start half and half.
                    .frame(minWidth: 160, idealWidth: 2000, maxWidth: .infinity,
                           minHeight: 80, idealHeight: 2000, maxHeight: .infinity)
                    .overlay {
                        Rectangle()
                            .strokeBorder(Color.accentColor.opacity(isFocused ? 0.55 : 0), lineWidth: 2)
                            .allowsHitTesting(false)
                    }
            }
        case .split(.sideBySide, let children):
            HSplitView {
                ForEach(children) { SplitNodeView(node: $0) }
            }
        case .split(.stacked, let children):
            VSplitView {
                ForEach(children) { SplitNodeView(node: $0) }
            }
        }
    }
}

/// A paused session (docs/mockups/27-paused.png): the terminal dims and a card offers Resume.
/// The dimming lets clicks through, so the output can still be selected and copied.
private struct PausedBanner: View {
    let session: TerminalSession
    @Environment(SessionStore.self) private var store

    var body: some View {
        if session.isFrozen {
            ZStack {
                Color.black.opacity(0.45)
                    .allowsHitTesting(false)
                card
                    .padding(DesignTokens.Spacing.lg)
            }
            .transition(.opacity)
        }
    }

    private var card: some View {
        let name = store.roomAgent(of: session)?.agent.name ?? store.label(for: session).title
        return VStack(alignment: .trailing, spacing: DesignTokens.Spacing.md) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.md) {
                StatusTile(style: .paused, size: 32)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("\(name) is paused")
                        .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Input is off. Resume the agent to continue this session.")
                        .font(.system(size: DesignTokens.TextSize.body))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button("Resume") { store.resume(session) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                // No Return shortcut: it would take Return from a terminal in another pane.
        }
        .padding(DesignTokens.Spacing.lg)
        .frame(maxWidth: 480)
        .background(.regularMaterial, in: .rect(cornerRadius: DesignTokens.Radius.card + 6))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.card + 6).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
    }
}
