import AppKit
import SwiftUI

/// The menu bar item: what every tab is doing, today's spending, quick actions.
struct MenuBarContent: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let tabs = store.tabs
        if tabs.isEmpty {
            Text("No open sessions")
        }
        ForEach(tabs) { tab in
            Button(title(for: tab)) { show(tab) }
        }
        Divider()
        if store.todaySpendUSD > 0 {
            Text("Today ≈ \(Format.dollars(store.todaySpendUSD)) at API prices")
            Divider()
        }
        Button("New Session") {
            NSApp.activate()
            store.newSessionFromCurrent()
        }
        Button("Launch Claude Code") {
            NSApp.activate()
            store.quickLaunch(AgentCatalog.defaultPreset)
        }
        Button("Spending Report…") {
            NSApp.activate()
            openWindow(id: "report")
        }
        Divider()
        Button("Quit ashTerm") { NSApp.terminate(nil) }
    }

    private func title(for tab: TerminalSession) -> String {
        let panes = store.panes(ofTab: tab.id)
        var parts = [panes.lazy.map { store.label(for: $0) }.first { $0.detail != nil }?.title ?? tab.displayName]
        let order: [(SessionStatus, String)] = [(.needsAttention, "waiting for you"), (.waitingForInput, "waiting for a task"), (.working, "working")]
        if let status = order.first(where: { item in panes.contains { $0.status == item.0 } }) {
            parts.append(status.1)
        }
        let cost = panes.compactMap(\.agentCostUSD).reduce(0, +)
        if panes.contains(where: \.billsByAPI) { parts.append("≈ " + Format.dollars(cost)) }
        return parts.joined(separator: " · ")
    }

    private func show(_ tab: TerminalSession) {
        NSApp.activate()
        store.sidebarSelection = tab.id
    }
}

/// Icon for the menu bar: a bell when something waits for the user.
struct MenuBarLabel: View {
    @Environment(SessionStore.self) private var store

    var body: some View {
        let waiting = store.sessions.filter { $0.status == .needsAttention }.count
        if waiting > 0 {
            Label("\(waiting)", systemImage: "bell.badge.fill")
                .labelStyle(.titleAndIcon)
        } else {
            Image(systemName: "terminal")
        }
    }
}
