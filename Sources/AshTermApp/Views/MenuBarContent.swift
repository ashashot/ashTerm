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
        // Each tab with its status symbol and word, as in docs/mockups/19-menu.png.
        ForEach(tabs) { tab in
            let item = entry(for: tab)
            Button { show(tab) } label: { Label(item.title, systemImage: item.symbol) }
        }
        Divider()
        if store.todaySpendUSD > 0 {
            Label("Today ≈ \(Format.dollars(store.todaySpendUSD)) at API prices", systemImage: "chart.bar")
            Divider()
        }
        Button {
            NSApp.activate()
            store.newSessionFromCurrent()
        } label: { Label("New session", systemImage: "plus") }
        Button {
            NSApp.activate()
            store.quickLaunch(AgentCatalog.defaultPreset)
        } label: { Label("Launch \(AgentCatalog.defaultPreset.title)", systemImage: "sparkles") }
        Button {
            NSApp.activate()
            openWindow(id: "report")
        } label: { Label("Spending report…", systemImage: "chart.bar") }
        Divider()
        Button { NSApp.terminate(nil) } label: { Label("Quit ashTerm", systemImage: "power") }
    }

    /// `Frontend · Working · ≈ $1.20` and the symbol of the most urgent status of the tab's panes.
    private func entry(for tab: TerminalSession) -> (title: String, symbol: String) {
        let panes = store.panes(ofTab: tab.id)
        var parts = [panes.lazy.map { store.label(for: $0) }.first { $0.detail != nil }?.title ?? tab.displayName]
        let order: [SessionStatus] = [.needsAttention, .waitingForInput, .working]
        let status = order.first { status in panes.contains { $0.status == status } }
        if let status { parts.append(DesignTokens.StatusStyle(status).title) }
        let cost = panes.compactMap(\.agentCostUSD).reduce(0, +)
        if panes.contains(where: \.billsByAPI) { parts.append("≈ " + Format.dollars(cost)) }
        return (parts.joined(separator: " · "), status.map { DesignTokens.StatusStyle($0).symbol } ?? "apple.terminal")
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
