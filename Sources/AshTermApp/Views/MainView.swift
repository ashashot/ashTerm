import SwiftUI

struct MainView: View {
    @Environment(SessionStore.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            SessionSidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 380)
        } detail: {
            if let session = store.selected {
                TerminalHost(session: session)
                    .id(session.id)
                    .ignoresSafeArea(.container, edges: .bottom)
            } else {
                ContentUnavailableView {
                    Label("Нет открытых сессий", systemImage: "terminal")
                } actions: {
                    Button("Новая сессия") { store.newSession() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .inspector(isPresented: $store.isInspectorPresented) {
            Group {
                if let session = store.selected {
                    SessionInspector(session: session)
                } else {
                    Text("Сессия не выбрана").foregroundStyle(.secondary)
                }
            }
            .inspectorColumnWidth(min: 260, ideal: 340, max: 520)
        }
        .navigationTitle(store.selected?.terminalTitle ?? store.selected?.displayName ?? "ashTerm")
        .navigationSubtitle(store.selected?.summary.activity ?? "")
        .toolbar {
            ToolbarItem {
                Button("Новая сессия", systemImage: "plus") { store.newSessionFromCurrent() }
            }
            ToolbarItem {
                Button("Информация о сессии", systemImage: "sidebar.trailing") {
                    store.isInspectorPresented.toggle()
                }
            }
        }
    }
}
