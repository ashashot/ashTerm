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

private struct PausedBanner: View {
    let session: TerminalSession

    var body: some View {
        if session.isFrozen {
            Label("The agent is paused: input is off. Resume it on the project overview.", systemImage: "pause.circle.fill")
                .font(.callout)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.orange.opacity(0.9), in: Capsule())
                .foregroundStyle(.black)
                .padding(.top, 8)
        }
    }
}
