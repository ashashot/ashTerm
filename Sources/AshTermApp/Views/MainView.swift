import AppKit
import SwiftUI

struct MainView: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.inspectorDock) private var dock = InspectorDock.auto
    @AppStorage(Preferences.inspectorBottomHeight) private var bottomHeight = 320.0
    @State private var isPortrait = false

    private var dockedAtBottom: Bool {
        dock == .bottom || (dock == .auto && isPortrait)
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            splitView
                .inspector(isPresented: Binding(
                    get: { store.isInspectorPresented && !dockedAtBottom && store.selectedProject == nil },
                    set: { store.isInspectorPresented = $0 }
                )) {
                    inspectorContent
                        .inspectorColumnWidth(min: 280, ideal: 360, max: 560)
                }
            if store.isInspectorPresented && dockedAtBottom && store.selectedProject == nil {
                InspectorResizeHandle(height: $bottomHeight)
                inspectorContent
                    .frame(height: bottomHeight)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.height > $0.size.width } action: { isPortrait = $0 }
        .navigationTitle(windowTitle)
        .navigationSubtitle(windowSubtitle)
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
                Menu {
                    Picker("Положение панели", selection: $dock) {
                        ForEach(InspectorDock.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Положение панели", systemImage: dockedAtBottom ? "rectangle.bottomthird.inset.filled" : "rectangle.trailingthird.inset.filled")
                }
                .help("Где показывать панель информации: справа или снизу")
            }
            ToolbarItem {
                Button("Информация о сессии", systemImage: dockedAtBottom ? "square.bottomhalf.filled" : "sidebar.trailing") {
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
                switch sheet.kind {
                case .launchAgent: AgentLaunchSheet()
                case .newProject: NewProjectSheet()
                case .addAgent(let path, let roomID): AddAgentSheet(projectPath: path, roomID: roomID)
                case .roomTask(let project, let agentID): RoomTaskSheet(projectPath: project, agentID: agentID)
                }
            }
            .environment(store)
        }
    }

    @ViewBuilder private var inspectorContent: some View {
        Group {
            if let session = store.selected {
                SessionInspector(session: session)
            } else if let past = store.selectedHistory {
                HistoryInspector(session: past)
            } else {
                Text("Сессия не выбрана").foregroundStyle(.secondary)
            }
        }
    }

    private var splitView: some View {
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
            } else if let project = store.selectedProject {
                ProjectDashboard(projectPath: project)
                    .id(project)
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
    }

    /// An agent is named by its role and project; its own terminal title goes below.
    private var windowTitle: String {
        if let session = store.selected {
            let label = store.label(for: session)
            return label.detail == nil ? session.terminalTitle ?? label.title : label.title
        }
        return store.selectedHistory?.name
            ?? store.selectedProject.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "ashTerm"
    }

    private var windowSubtitle: String {
        guard let session = store.selected else { return "" }
        let label = store.label(for: session)
        return (label.detail == nil ? session.summary.activity : session.terminalTitle ?? label.detail) ?? ""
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
            AgentPresetMenuItems { store.quickLaunch($0) }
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

enum InspectorDock: String, CaseIterable, Identifiable {
    case auto, right, bottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Авто (снизу на вертикальном окне)"
        case .right: "Справа"
        case .bottom: "Снизу"
        }
    }
}

/// Drag handle above the bottom-docked inspector.
private struct InspectorResizeHandle: View {
    @Binding var height: Double
    @State private var startHeight: Double?

    var body: some View {
        Divider()
            .overlay {
                Color.clear
                    .frame(height: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = startHeight ?? height
                                startHeight = start
                                height = min(max(start - value.translation.height, 120), 900)
                            }
                            .onEnded { _ in startHeight = nil }
                    )
            }
    }
}
