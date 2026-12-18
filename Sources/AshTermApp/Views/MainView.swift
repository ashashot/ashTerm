import AppKit
import SwiftUI

struct MainView: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.inspectorDock) private var dock = InspectorDock.auto
    @AppStorage(Preferences.inspectorBottomHeight) private var bottomHeight = 320.0
    @AppStorage(Preferences.onboardingCompleted) private var onboardingCompleted = false
    #if DEBUG
    @Environment(\.openSettings) private var openSettings
    #endif
    @Environment(\.openWindow) private var openWindow
    @State private var isPortrait = false
    @State private var isNarrow = false
    @State private var showOnboarding = false

    private var dockedAtBottom: Bool {
        dock == .bottom || (dock == .auto && isPortrait)
    }

    /// Under 980 pt the right inspector gives way first in Auto, so the terminal keeps its room
    /// (docs/mockups/SPEC-2.0.md); the user's choice to show it is kept for when the window grows.
    private var inspectorFits: Bool {
        dock != .auto || !isNarrow
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            splitView
                .inspector(isPresented: Binding(
                    get: { store.isInspectorPresented && !dockedAtBottom && inspectorFits && store.selectedProject == nil },
                    set: { store.isInspectorPresented = $0 }
                )) {
                    inspectorContent
                        .inspectorColumnWidth(min: 280, ideal: 300, max: 560)
                }
            if store.isInspectorPresented && dockedAtBottom && store.selectedProject == nil {
                InspectorResizeHandle(height: $bottomHeight)
                inspectorContent
                    .frame(height: bottomHeight)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.height > $0.size.width } action: { isPortrait = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.width < 980 } action: { isNarrow = $0 }
        .navigationTitle(windowTitle)
        .toolbar {
            // A project brings its own toolbar (docs/mockups/01-project.png).
            // History brings Output, Timeline and Reopen (docs/mockups/05-timeline.png).
            if store.selectedProject == nil && store.selectedHistory == nil {
                // One group as in docs/mockups/31-session.png: find, split, and the rest under More.
                ToolbarItemGroup {
                    Button("Find", systemImage: "magnifyingglass") {
                        store.selected?.terminalView.find(.showFindPanel)
                    }
                    .help("Find in the terminal (⌘F)")
                    .disabled(store.selected == nil)
                    Menu {
                        Button("Split Vertically") { store.split(.sideBySide) }
                        Button("Split Horizontally") { store.split(.stacked) }
                    } label: {
                        Label("Split", systemImage: "rectangle.split.2x1")
                    } primaryAction: {
                        store.split(.sideBySide)
                    }
                    .help("Split the pane: side by side (⌘D) or stacked (⇧⌘D)")
                    .disabled(store.selected == nil)
                    MoreMenu(dock: $dock)
                }
            }
            if store.selectedProject == nil {
                ToolbarItem {
                    Button("Session Info", systemImage: dockedAtBottom ? "square.bottomhalf.filled" : "sidebar.trailing") {
                        store.isInspectorPresented.toggle()
                    }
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
            Button(termination.kind == .closeSession ? "Terminate All and Close" : "Terminate All",
                   role: .destructive) {
                store.perform(termination)
            }
            // Return confirms, like closing a busy tab in Terminal.app; Escape cancels.
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { termination in
            Text("Will be terminated: \(termination.jobsDescription).")
        }
        .alert("Clear all history?", isPresented: $store.isConfirmingClearHistory) {
            Button("Clear", role: .destructive) { store.clearHistory() }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(Format.count(store.history.count, "closed session", "closed sessions")) will be deleted with their commands, agent actions and saved output. Open sessions stay. This cannot be undone.")
        }
        .background(CloseButtonQuitsApp())
        .onChange(of: store.wantsReport, initial: true) {
            guard store.wantsReport else { return }
            store.wantsReport = false
            openWindow(id: "report")
        }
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
        .onAppear {
            showOnboarding = !onboardingCompleted
            #if DEBUG
            // `-DebugSelect <path or id>` opens a project or session at launch, for screenshots.
            if let selection = UserDefaults.standard.string(forKey: "DebugSelect") {
                store.sidebarSelection = selection
            }
            // `-DebugReport YES` opens the spending report at launch.
            if UserDefaults.standard.bool(forKey: "DebugReport") { openWindow(id: "report") }
            // `-DebugSettings <page>` opens Settings on that page at launch.
            if let page = UserDefaults.standard.string(forKey: "DebugSettings") {
                UserDefaults.standard.set(page, forKey: "settingsPage")
                openSettings()
            }
            // `-DebugSheet launchAgent|newProject|addAgent|roomTask:<agent id>` opens a sheet at launch.
            if let sheet = UserDefaults.standard.string(forKey: "DebugSheet") {
                let project = store.selectedProject ?? store.currentDirectory
                store.presentedSheet = switch sheet {
                case "newProject": .newProject
                case "addAgent": .addAgent(project)
                case let id where id.hasPrefix("roomTask:"): .roomTask(project, String(id.dropFirst("roomTask:".count)))
                default: .launchAgent
                }
            }
            #endif
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView {
                showOnboarding = false
                onboardingCompleted = true
            }
        }
    }

    @ViewBuilder private var inspectorContent: some View {
        Group {
            if let session = store.selected {
                SessionInspector(session: session)
            } else if let past = store.selectedHistory {
                HistoryInspector(session: past)
            } else {
                Text("No session selected").foregroundStyle(.secondary)
            }
        }
    }

    private var splitView: some View {
        NavigationSplitView {
            SessionSidebar()
                .navigationSplitViewColumnWidth(min: 216, ideal: 248, max: 380)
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
            } else if store.projects.isEmpty {
                // docs/mockups/23-empty.png: no projects and nothing open.
                ContentUnavailableView {
                    Label("Start your first project", systemImage: "folder.badge.plus")
                } description: {
                    Text("Create a project, add an existing folder or open a shell.")
                } actions: {
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        Button("New session") { store.newSession() }
                        Button("Add existing folder…") { store.chooseExistingProject() }
                        Button("New project") { store.presentedSheet = .newProject }
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent)
                    }
                    .controlSize(.large)
                }
            } else {
                // docs/mockups/32-no-sessions.png
                ContentUnavailableView {
                    Label("No open sessions", systemImage: "apple.terminal")
                } description: {
                    Text("Start a shell or launch an agent.")
                } actions: {
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        Button("Launch agent") { store.presentedSheet = .launchAgent }
                        Button("New session") { store.newSession() }
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent)
                    }
                    .controlSize(.large)
                }
            }
        }
    }

    /// The path to what is shown, as in docs/mockups/31-session.png: `ashTerm › Main › Frontend`
    /// for a room agent. Other sessions keep their terminal title or session label.
    private var windowTitle: Text {
        if let session = store.selected {
            if let (agent, project) = store.roomAgent(of: session) {
                let room = store.rooms[project]?.room(of: agent)?.name
                let role = store.role(id: agent.roleID)?.title ?? agent.roleID
                let path = [URL(fileURLWithPath: project).lastPathComponent, room, role]
                    .compactMap(\.self)
                    .joined(separator: " › ")
                return Text(verbatim: path)
            }
            let label = store.label(for: session)
            return Text(verbatim: label.detail == nil ? session.terminalTitle ?? label.title : label.title)
        }
        if let name = store.selectedHistory?.name
            ?? store.selectedProject.map({ URL(fileURLWithPath: $0).lastPathComponent }) {
            return Text(verbatim: name)
        }
        return store.projects.isEmpty ? Text("Projects") : Text("Sessions")
    }

    private var alertTitle: LocalizedStringKey {
        guard let termination = store.pendingTermination else { return "" }
        switch termination.kind {
        case .closeSession where termination.sessions.count > 1:
            return "Close the tab “\(termination.session.displayName)” and all its panes?"
        case .closeSession: return "Close the session “\(termination.session.displayName)”?"
        case .stopJobs: return "Terminate processes in “\(termination.session.displayName)”?"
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

/// Toolbar overflow: what used to be separate toolbar buttons — sessions, projects, agents
/// and the panel position — so every entry point stays one click away.
private struct MoreMenu: View {
    @Binding var dock: InspectorDock
    @Environment(SessionStore.self) private var store

    var body: some View {
        Menu {
            Button("New Session") { store.newSessionFromCurrent() }
            Button("New Project…") { store.presentedSheet = .newProject }
            Button("Add Existing Folder…") { store.chooseExistingProject() }
            Divider()
            Section("Launch") {
                AgentPresetMenuItems { store.quickLaunch($0) }
                Button("Launch Agent…") { store.presentedSheet = .launchAgent }
            }
            let recent = RecentProjects.all
            if !recent.isEmpty {
                Menu("Recent Projects") {
                    ForEach(recent, id: \.self) { path in
                        Button(Format.abbreviatePath(path)) {
                            store.quickLaunch(AgentCatalog.defaultPreset, in: path)
                        }
                    }
                }
            }
            Divider()
            Picker("Panel Position", selection: $dock) {
                ForEach(InspectorDock.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .help("New session, new project, launch an agent, panel position")
    }
}

enum InspectorDock: String, CaseIterable, Identifiable {
    case auto, right, bottom

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .auto: "Auto (bottom in a tall window)"
        case .right: "Right"
        case .bottom: "Bottom"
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
