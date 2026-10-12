import AppKit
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
                VStack(spacing: 0) {
                    PaneLayoutView(tabID: session.tabID)
                    Divider()
                    SessionStatusBar(session: session)
                }
                .ignoresSafeArea(.container, edges: .bottom)
            } else if let past = store.selectedHistory {
                HistoryDetailView(session: past)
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
                } else if let past = store.selectedHistory {
                    HistoryInspector(session: past)
                } else {
                    Text("Сессия не выбрана").foregroundStyle(.secondary)
                }
            }
            .inspectorColumnWidth(min: 280, ideal: 360, max: 560)
        }
        .navigationTitle(store.selected?.terminalTitle ?? store.selected?.displayName ?? store.selectedHistory?.name ?? "ashTerm")
        .navigationSubtitle(store.selected?.summary.activity ?? "")
        .toolbar {
            ToolbarItem {
                Button("Новый проект", systemImage: "folder.badge.plus") { store.presentedSheet = .newProject }
                    .help("Новый проект: папка, git, шаблон и агент (⌘⇧N)")
            }
            ToolbarItem {
                AgentMenu()
            }
            ToolbarItem {
                Button("Новая сессия", systemImage: "plus") { store.newSessionFromCurrent() }
            }
            ToolbarItem {
                Button("Информация о сессии", systemImage: "sidebar.trailing") {
                    store.isInspectorPresented.toggle()
                }
            }
        }
        .alert(
            alertTitle,
            isPresented: Binding(
                get: { store.pendingTermination != nil },
                set: { if !$0 { store.pendingTermination = nil } }
            ),
            presenting: store.pendingTermination
        ) { termination in
            Button(termination.kind == .closeSession ? "Завершить всё и закрыть" : "Завершить всё",
                   role: .destructive) {
                store.perform(termination)
            }
            // Return confirms, like closing a busy tab in Terminal.app; Escape cancels.
            .keyboardShortcut(.defaultAction)
            Button("Отмена", role: .cancel) {}
        } message: { termination in
            Text("Будет завершено: \(termination.jobsDescription).")
        }
        .alert("Стереть всю историю?", isPresented: $store.isConfirmingClearHistory) {
            Button("Стереть", role: .destructive) { store.clearHistory() }
                .keyboardShortcut(.defaultAction)
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Будут удалены \(Format.count(store.history.count, "закрытая сессия", "закрытые сессии", "закрытых сессий")) с командами, действиями агентов и сохранённым выводом. Открытые сессии останутся. Отменить это нельзя.")
        }
        .background(CloseButtonQuitsApp())
        .sheet(item: $store.presentedSheet) { sheet in
            NavigationStack {
                switch sheet {
                case .launchAgent: AgentLaunchSheet()
                case .newProject: NewProjectSheet()
                }
            }
            .environment(store)
        }
    }

    private var alertTitle: String {
        guard let termination = store.pendingTermination else { return "" }
        switch termination.kind {
        case .closeSession where termination.sessions.count > 1:
            return "Закрыть вкладку «\(termination.session.displayName)» и все её панели?"
        case .closeSession: return "Закрыть сессию «\(termination.session.displayName)»?"
        case .stopJobs: return "Завершить процессы в «\(termination.session.displayName)»?"
        }
    }
}

/// The window's close button goes through app termination, so quitting and closing the
/// only window share one confirmation instead of the window vanishing before we can ask.
private struct CloseButtonQuitsApp: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { @MainActor in
            guard let button = view.window?.standardWindowButton(.closeButton) else { return }
            button.target = NSApp
            button.action = #selector(NSApplication.terminate(_:))
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Toolbar button: one click starts Claude Code in the current folder; the menu has the rest.
private struct AgentMenu: View {
    @Environment(SessionStore.self) private var store

    var body: some View {
        Menu {
            ForEach(AgentCatalog.presets) { preset in
                Button(preset.title) { store.quickLaunch(preset) }
            }
            Divider()
            Button("Новый проект…") { store.presentedSheet = .newProject }
            Button("Запустить агента…") { store.presentedSheet = .launchAgent }
            let recent = RecentProjects.all
            if !recent.isEmpty {
                Divider()
                Menu("Недавние проекты") {
                    ForEach(recent, id: \.self) { path in
                        Button(Format.abbreviatePath(path)) {
                            store.quickLaunch(AgentCatalog.defaultPreset, in: path)
                        }
                    }
                }
            }
        } label: {
            Label("Claude Code", systemImage: "sparkles")
        } primaryAction: {
            store.quickLaunch(AgentCatalog.defaultPreset)
        }
        .help("Запустить Claude Code в активной сессии (в домашней папке — спросит, где; если сессия занята — в новой)")
    }
}
