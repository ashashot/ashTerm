import AppKit
import AshCore
import Foundation
import Observation

/// A destructive action waiting for the user's confirmation.
@MainActor
struct PendingTermination: Identifiable {
    enum Kind {
        /// Close the session and terminate everything it started.
        case closeSession
        /// Terminate everything the session started, keep the shell.
        case stopJobs
    }

    let id = UUID()
    /// The pane the action was asked for; it names the dialog.
    let session: TerminalSession
    let kind: Kind
    /// Every pane affected: one for a pane, all of them when closing a whole tab.
    var sessions: [TerminalSession]

    init(session: TerminalSession, kind: Kind, sessions: [TerminalSession]? = nil) {
        self.session = session
        self.kind = kind
        self.sessions = sessions ?? [session]
    }

    var jobsDescription: String {
        sessions.map { $0.summary.jobsDescription() }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// A sheet the store asks for; `projectRoom` carries the project it belongs to.
struct StoreSheet: Identifiable {
    enum Kind: Equatable {
        case launchAgent
        case newProject
        /// A new agent for one room of a project.
        case addAgent(project: String, roomID: String)
        /// A new task for one agent of the room, typed into its session.
        case roomTask(project: String, agentID: String)
    }

    let kind: Kind
    let id = UUID()

    init(_ kind: Kind) { self.kind = kind }

    static var launchAgent: StoreSheet { .init(.launchAgent) }
    static var newProject: StoreSheet { .init(.newProject) }
    static func addAgent(_ path: String, room: String = Room.mainID) -> StoreSheet {
        .init(.addAgent(project: path, roomID: room))
    }
    static func roomTask(_ project: String, _ agentID: String) -> StoreSheet {
        .init(.roomTask(project: project, agentID: agentID))
    }
}

/// What a room agent is doing right now, for the sidebar and the room sheet.
enum RoomActivity: Equatable {
    case working
    /// The agent runs but has no task: it waits for the next one.
    case waitingForTask
    case needsAttention
    case paused
    /// The session lives but the agent in it has exited.
    case idle
    case closed
}

@MainActor @Observable
final class SessionStore {
    /// Every pane of every tab.
    private(set) var sessions: [TerminalSession] = []
    /// The focused pane, or a history entry.
    var selectedID: TerminalSession.ID?
    /// Arrangement of each tab's panes, keyed by tab ID.
    private(set) var layouts: [String: SplitNode] = [:]
    /// The pane to focus when a tab is selected again.
    @ObservationIgnored private var lastFocused: [String: String] = [:]
    var isInspectorPresented = true
    var pendingTermination: PendingTermination?
    var presentedSheet: StoreSheet?
    /// Closed sessions, most recent first, filtered by `historySearch`.
    private(set) var history: [HistorySession] = []
    var historySearch = "" { didSet { reloadHistory() } }
    /// Asks before wiping the history.
    var isConfirmingClearHistory = false
    /// Projects and grouping folders under the projects folder.
    private(set) var projects: [ProjectNode] = []
    /// Folders the user added by hand, connected or not.
    private(set) var externalProjectPaths = SessionStore.storedExternalProjects().map(\.path)
    /// Added folders that are not there now. They are in neither `projects` nor `rooms`.
    private(set) var unavailableProjectPaths: [String] = []
    @ObservationIgnored private var scanGeneration = 0
    /// Projects created in this run that the scan does not report yet.
    @ObservationIgnored private var unscannedCreations = Set<String>()
    /// An added folder to select once a scan lists it, unless the user has moved on by then.
    @ObservationIgnored private var pendingSelection: (path: String, previous: String?)?
    /// Rooms of the projects that have one, by folder; refreshed with the scan.
    var rooms: [String: Roster] = [:] {
        didSet {
            for (project, roster) in rooms where oldValue[project] != roster {
                refreshTaskDelivery(project, roster: roster)
                restoreUnreadMail(project, roster: roster)
            }
            for project in oldValue.keys where rooms[project] == nil {
                taskDeliveries[project] = nil
                meteredTasks[project] = nil
                taskBudgetTrees[project] = nil
                taskTransitions[project] = nil
            }
        }
    }
    @ObservationIgnored var taskDeliveries: [String: ProjectTaskDelivery] = [:]
    @ObservationIgnored var taskBudgetTrees: [String: TaskBudgetTree] = [:]
    @ObservationIgnored var meteredTasks: [String: [String: [String]]] = [:]
    @ObservationIgnored private var checkedRecovery = Set<String>()
    @ObservationIgnored private var warnedLimits: [String: Double] = [:]
    @ObservationIgnored private var usageLedgers: [String: AgentUsageLedger] = [:]
    @ObservationIgnored var taskTransitions: [String: TaskTransitions] = [:]
    @ObservationIgnored var attentionLedger = AttentionLedger()
    @ObservationIgnored var remoteNotifications = RemoteNotifications()
    /// A clicked notification whose project is not loaded yet, right after launch.
    @ObservationIgnored private var pendingTarget: NotificationTarget?
    /// The task a clicked notification is about; the task list scrolls to it and clears this.
    var revealedTask: String?
    /// Set to ask the main window for the spending report.
    var wantsReport = false
    @ObservationIgnored private var usageAlerts = UsageAlerts()
    @ObservationIgnored private var usageCheckedAt = Date.distantPast
    @ObservationIgnored var taskQuotaReadings: [TaskQuotaProvider: SidebarQuota] = [:]
    /// Sessions whose running command is a coding agent.
    @ObservationIgnored private var agentCommands: Set<TerminalSession.ID> = []
    var taskRevision = 0
    @ObservationIgnored let roleStore = RoleStore(url: HistoryRecorder.supportDirectory.appendingPathComponent("roles.json"))
    /// Built-in roles with the user's edits, and the user's own.
    private(set) var roles: [AgentRole] = []
    /// Where "New project" creates the folder when started from a group.
    var newProjectParent: String?
    /// Preset the launch sheet opens with, when a quick launch needs a choice first.
    var launchPresetID: String?
    /// Agent spending today across all sessions, refreshed periodically.
    private(set) var todaySpendUSD: Double = 0
    @ObservationIgnored let recorder = HistoryRecorder()
    /// Local services of the projects.
    @ObservationIgnored let services = ServiceController()
    @ObservationIgnored private var dailyBudgetWarnedOn: Date?
    /// Sessions already warned about exceeding the budget.
    private(set) var overBudget: Set<TerminalSession.ID> = []

    @ObservationIgnored private let monitor = SessionMonitor()
    @ObservationIgnored private var controlServer: ControlServer?
    /// Follows every session's process tree to catch commands too short for the monitor.
    @ObservationIgnored private lazy var spawnWatcher = SpawnWatcher { [weak self] process in
        Task { @MainActor in self?.handleSpawn(process) }
    }
    @ObservationIgnored private var monitorTask: Task<Void, Never>?

    var selected: TerminalSession? {
        sessions.first { $0.id == selectedID }
    }

    /// One entry per tab: its first pane.
    var tabs: [TerminalSession] {
        sessions.filter { $0.id == $0.tabID }
    }

    func panes(ofTab tabID: String) -> [TerminalSession] {
        (layouts[tabID]?.paneIDs ?? [tabID]).compactMap { id in sessions.first { $0.id == id } }
    }

    /// What the sidebar highlights: the selected pane's tab, or a history entry.
    var sidebarSelection: String? {
        get { selected?.tabID ?? selectedID }
        set {
            guard let newValue else { return }
            if let tab = tabs.first(where: { $0.id == newValue }) {
                selectedID = lastFocused[tab.id].flatMap { id in sessions.contains { $0.id == id } ? id : nil } ?? tab.id
            } else {
                selectedID = newValue
            }
        }
    }

    /// Called when a pane's terminal gains keyboard focus.
    func focus(_ session: TerminalSession) {
        lastFocused[session.tabID] = session.id
        if selectedID != session.id, sessions.contains(where: { $0.id == session.id }) { selectedID = session.id }
    }

    /// The project whose dashboard is shown: its folder path stands in the selection.
    var selectedProject: String? {
        guard let selectedID, selectedID.hasPrefix("/") else { return nil }
        return selectedID
    }

    var selectedHistory: HistorySession? {
        guard selected == nil else { return nil }
        return history.first { $0.id == selectedID }
    }

    /// Sessions running anything besides their shell.
    var busySessions: [TerminalSession] {
        sessions.filter { !$0.summary.jobs.isEmpty }
    }

    init() {
        Preferences.register()
        // Sessions used to be saved for restore; the key is stale now that they are not.
        UserDefaults.standard.removeObject(forKey: "restorableSessions")
        ShellIntegration.install()
        Notifier.shared.setUp()
        Notifier.shared.onOpen = { [weak self] in self?.open($0) }
        roles = roleStore.all()
        services.attach(self)
        // `open -a ashTerm --env ASHTERM_INITIAL_COMMAND='…'` runs a command in a session of its own.
        let initialCommand = ProcessInfo.processInfo.environment["ASHTERM_INITIAL_COMMAND"]
        newSession(command: initialCommand)
        startMonitoring()
        startControlServer()
        RemoteAccess.shared.attach(self)
        reloadProjects()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadProjects() }
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadProjects() }
            }
        }
        Task {
            await recorder.prepare(openIDs: Set(sessions.map(\.id)))
            reloadHistory()
        }
    }

    // MARK: Lifecycle

    @discardableResult
    func newSession(in directory: String? = nil, command: String? = nil) -> TerminalSession {
        var directory = directory, command = command
        // Nothing runs for a disconnected project: the shell opens in the home folder instead.
        if let requested = directory, refuseUnavailable(requested) {
            directory = nil
            command = nil
        }
        let session = TerminalSession(workingDirectory: directory ?? NSHomeDirectory(), initialCommand: command)
        openSession(session)
        return session
    }

    func openSession(_ session: TerminalSession) {
        session.onExit = { [weak self] session in
            // Like Terminal.app: a shell that exits closes its tab.
            guard let self else { return }
            remove(session)
            Task {
                await self.recorder.sessionEnded(session)
                self.reloadHistory()
                // With nothing left open, show what just happened instead of an empty window.
                if self.sessions.isEmpty { self.selectedID = session.id }
            }
        }
        session.onEvent = { [weak self] session, event in self?.handle(event, from: session) }
        session.onFocus = { [weak self] session in self?.focus(session) }
        sessions.append(session)
        layouts[session.id] = .pane(session.id)
        selectedID = session.id
        session.start()
        if let shell = session.shellPID { spawnWatcher.watch(shell) }
        recorder.sessionStarted(session)
    }

    /// Splits the focused pane: a new shell in the same folder, next to or below it.
    func split(_ axis: SplitAxis) {
        guard let current = selected, let layout = layouts[current.tabID] else { return }
        let tabID = current.tabID
        let pane = newSession(in: current.summary.workingDirectory ?? current.workingDirectory)
        // newSession made it a tab of its own; fold it into the current one.
        layouts[pane.id] = nil
        pane.tabID = tabID
        layouts[tabID] = layout.inserting(pane.id, after: current.id, axis: axis)
        if let index = sessions.firstIndex(where: { $0.id == pane.id }),
           let anchor = sessions.lastIndex(where: { $0.tabID == tabID && $0.id != pane.id }) {
            sessions.move(fromOffsets: IndexSet(integer: index), toOffset: anchor + 1)
        }
        selectedID = pane.id
    }

    /// Moves focus to the next or previous pane of the current tab.
    func focusPane(offset: Int) {
        guard let current = selected else { return }
        let ids = layouts[current.tabID]?.paneIDs ?? []
        guard ids.count > 1, let index = ids.firstIndex(of: current.id) else { return }
        selectedID = ids[(index + offset + ids.count) % ids.count]
    }

    /// New session next to the current one, in its directory.
    func newSessionFromCurrent() {
        let directory = selected.map { $0.summary.workingDirectory ?? $0.workingDirectory } ?? selectedProject
        newSession(in: directory)
    }

    var currentDirectory: String {
        selected.map { $0.summary.workingDirectory ?? $0.workingDirectory } ?? selectedProject ?? NSHomeDirectory()
    }

    /// Whether a command can be typed into the active session: only its shell is running.
    var canRunInActiveSession: Bool {
        guard let selected, selected.isRunning, !selected.isFrozen else { return false }
        return selected.summary.jobs.isEmpty
    }

    /// Quick launches and room agents without a saved approval skip the launch form.
    func confirmFullAccess(for preset: AgentPreset, in directory: String) -> Bool {
        guard let warning = preset.fullAccessWarning else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = InterfaceLanguage.current.text("Launch Codex with full access?")
        alert.informativeText = InterfaceLanguage.current.text("\(warning)\n\nFolder: \(directory)")
        alert.addButton(withTitle: InterfaceLanguage.current.text("Cancel")).keyEquivalent = "\r"
        alert.addButton(withTitle: InterfaceLanguage.current.text("Launch with Full Access"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// One-click start: in the active session when it is free, otherwise in a new one.
    /// With no folder given and the session in the home folder, an agent would see everything,
    /// and that is rarely meant, so the launch sheet asks where instead.
    /// A local preset without a chosen model opens the sheet too, where the model is picked.
    func quickLaunch(_ preset: AgentPreset, in directory: String? = nil) {
        if (directory == nil && currentDirectory == NSHomeDirectory()) || (preset.usesLocalModel && LocalModels.model.isEmpty) {
            launchPresetID = preset.id
            presentedSheet = .launchAgent
        } else {
            guard confirmFullAccess(for: preset, in: directory ?? currentDirectory) else { return }
            launch(preset, in: directory, inCurrentSession: canRunInActiveSession)
        }
    }

    /// Starts an agent in a new session (or the current one) in `directory`.
    func launch(_ preset: AgentPreset, in directory: String? = nil, prompt: String? = nil, inCurrentSession: Bool = false) {
        let directory = directory ?? currentDirectory
        guard !refuseUnavailable(directory) else { return }
        let command = preset.command(prompt: prompt, workingDirectory: directory)
        RecentProjects.add(directory)
        if inCurrentSession, let selected, selected.isRunning {
            let current = selected.summary.workingDirectory ?? selected.workingDirectory
            selected.runCommand(current == directory ? command : "cd \(Shell.quote(directory)) && \(command)")
        } else {
            newSession(in: directory, command: command)
        }
    }

    /// Starts an already prepared command line in a new session in `directory`. Returns `nil`,
    /// with the reason in `roomError`, when the folder is not available: callers bind the
    /// session to an agent, so no other folder will do.
    @discardableResult
    func launch(command: String, in directory: String) -> TerminalSession? {
        guard !refuseUnavailable(directory) else { return nil }
        RecentProjects.add(directory)
        return newSession(in: directory, command: command)
    }

    /// The live session a room agent runs in, when it was launched from ashTerm.
    func session(for agent: RoomAgent) -> TerminalSession? {
        guard let sessionID = agent.sessionID else { return nil }
        return sessions.first { $0.id == sessionID }
    }

    /// What the agent of a room is doing; drives the dot and the label in the UI.
    func activity(of agent: RoomAgent) -> RoomActivity {
        guard let session = session(for: agent) else { return .closed }
        if session.isFrozen { return .paused }
        guard !session.summary.jobs.isEmpty else { return .idle }
        switch session.status {
        case .needsAttention: return .needsAttention
        case .waitingForInput: return .waitingForTask
        case .working, nil: return .working
        }
    }

    // MARK: Rooms

    /// Lines waiting to be typed into agents' sessions, by agent ID.
    @ObservationIgnored var pendingNotes: [String: [String]] = [:]
    /// Project chats that have been opened or written to, by project folder.
    var chats: [String: [ChatMessage]] = [:]
    /// The last failure of a room operation, shown on the dashboard.
    var roomError: String?
    /// The result of the last bulk relaunch, as one line next to the buttons.
    var relaunchNotice: String?
    /// Agents whose session waits for the user: a permission menu or a raised attention.
    /// Refreshed on every monitor tick; the project dashboard lists its own.
    var approvals: [PendingApproval] = []
    /// When each session was first seen waiting, so the dashboard shows how long it waits.
    @ObservationIgnored var waitingSince: [String: Date] = [:]
    /// The fallback to a local model is checked every few seconds, not on every tick.
    @ObservationIgnored var lastFallbackCheck = Date.distantPast
    /// Agents the user was told cannot fall back (no local model chosen), so they are told once.
    @ObservationIgnored var fallbackWarned: Set<String> = []
    /// Agents the user put back on their paid model, by when: left alone for an hour, so a
    /// limit that has not reset yet does not bounce them straight back to the local model.
    @ObservationIgnored var switchedBackAt: [String: Date] = [:]

    /// Changes the roster on disk and in memory at once, so the UI does not wait for a rescan.
    func changeRoster(_ project: String, _ change: () throws -> Void) {
        do {
            try change()
            rooms[project] = RoomStore.load(project: project)
            roomError = nil
            arrangeLeads(project)
            reloadProjects()
        } catch {
            roomError = error.localizedDescription
        }
    }

    /// Ends the agent's session and takes it out of the room.
    func removeAgent(_ agent: RoomAgent, project: String) {
        endSession(of: agent)
        changeRoster(project) { try RoomStore.removeAgent(project: project, id: agent.id) }
    }

    func removeRoom(_ room: Room, project: String) {
        guard let roster = rooms[project], roster.rooms.count > 1 else { return }
        roster.agents(in: room.id).forEach(endSession(of:))
        changeRoster(project) { try RoomStore.removeRoom(project: project, id: room.id) }
    }

    func endSession(of agent: RoomAgent) {
        guard let session = session(for: agent) else { return }
        // Closing moves the selection; the user stays on the dashboard.
        let shown = selectedID
        perform(PendingTermination(session: session, kind: .closeSession))
        if shown?.hasPrefix("/") == true { selectedID = shown }
    }

    // MARK: Roles

    func role(id: String) -> AgentRole? {
        roles.first { $0.id == id }
    }

    func saveRole(_ role: AgentRole) throws {
        try roleStore.save(role)
        roles = roleStore.all()
    }

    func removeRole(id: String) throws {
        try roleStore.remove(id: id)
        roles = roleStore.all()
    }

    /// Everything agents have used, for the project dashboards.
    func agentUsage() async -> [UsageRecord] {
        (try? await recorder.store?.usage(from: .distantPast, to: .distantFuture)) ?? []
    }

    // MARK: Projects

    /// Rescans the projects folder in the background; cheap enough to run on every activation.
    /// Project rooms are read along the way, so the sidebar knows who lives in each project.
    func reloadProjects() {
        let root = projectsRootURL
        let claude = ClaudeCode.configDirectory(environment: nil).appendingPathComponent("projects")
        let external = Self.storedExternalProjects()
        scanGeneration += 1
        let generation = scanGeneration
        Task {
            let scan = await Task.detached(priority: .utility) {
                let scanned = ProjectScanner.scan(root: root, claudeProjects: claude)
                let merged = ProjectScanner.merge(scanned, external: external, claudeProjects: claude)
                return (scanned: Self.projectPaths(in: scanned), nodes: merged.nodes, unavailable: merged.unavailable,
                        rooms: Self.rooms(in: merged.nodes))
            }.value
            // A newer scan was started meanwhile, say after an unmount: this one is stale.
            guard generation == scanGeneration else { return }
            if scan.unavailable != unavailableProjectPaths { unavailableProjectPaths = scan.unavailable }
            if scan.nodes != projects { projects = scan.nodes }
            if scan.rooms != rooms { rooms = scan.rooms }
            let clicked = pendingTarget
            pendingTarget = nil
            // A created project the scan now finds by itself needs no entry of its own.
            let found = unscannedCreations.intersection(scan.scanned)
            if !found.isEmpty {
                unscannedCreations.subtract(found)
                store(Self.storedExternalProjects().filter { !found.contains($0.path) })
            }
            // The dashboard of a project that left the list, removed or disconnected, closes.
            if let selectedProject, !scan.nodes.flatMap(\.projectTree).contains(where: { $0.path == selectedProject }) {
                selectedID = sessions.first?.id
            }
            if let pending = pendingSelection {
                pendingSelection = nil
                let node = scan.nodes.flatMap(\.projectTree).first { ExternalProject.resolve($0.path) == pending.path }
                if let node, selectedID == pending.previous { selectedID = node.path }
            }
            if let clicked, let project = clicked.project, rooms[project] != nil { open(clicked) }
            for project in scan.rooms.keys where checkedRecovery.insert(project).inserted {
                guard UserDefaults.standard.bool(forKey: "recoverWork:" + project),
                      let roster = rooms[project], let assigned = meteredTasks[project] else { continue }
                let selection = selectedID
                for agent in roster.agents where assigned[agent.id] != nil && !roster.isPaused(agent) {
                    guard session(for: agent) == nil else { continue }
                    if agent.worktree && !FileManager.default.fileExists(atPath: agent.directory) {
                        roomError = "Cannot resume \(agent.name). The task worktree is missing."
                        notifyFailure(of: agent, project: project, reason: "The task worktree is missing.")
                        continue
                    }
                    if relaunch(agent, project: project, resume: true, allowFullAccessPrompt: false) == nil {
                        notifyFailure(of: agent, project: project, reason: roomError ?? "It could not be started.")
                    }
                }
                selectedID = selection
            }
        }
    }

    private nonisolated static func rooms(in nodes: [ProjectNode]) -> [String: Roster] {
        var rooms: [String: Roster] = [:]
        for project in nodes.flatMap(\.projectTree) where project.markers.contains(.room) {
            if let room = RoomStore.load(project: project.path) { rooms[project.path] = room }
        }
        return rooms
    }

    private nonisolated static func projectPaths(in nodes: [ProjectNode]) -> Set<String> {
        Set(nodes.flatMap(\.projectTree).map { ExternalProject.resolve($0.path) })
    }

    // MARK: External projects

    /// Adds exactly this folder as a project; the next scan lists and selects it. Adding a
    /// folder again accepts the volume it is on now.
    func addExternalProject(_ path: String) throws {
        let project = ExternalProject(folder: path)
        try ProjectAvailability.requireRoot(project.path)
        guard project.isAvailable else { throw CocoaError(.fileReadNoPermission) }
        // A project the list already shows gets no entry, so it offers no pointless Remove.
        if externalProjectPaths.contains(project.path) || !Self.projectPaths(in: projects).contains(project.path) {
            register(project)
        }
        unscannedCreations.remove(project.path)
        pendingSelection = (project.path, selectedID)
        reloadProjects()
    }

    /// Forgets the folder; nothing on disk is touched.
    func removeExternalProject(_ path: String) {
        store(Self.storedExternalProjects().filter { $0.path != path })
        unavailableProjectPaths.removeAll { $0 == path }
        unscannedCreations.remove(path)
        // A folder the scan finds by itself stays; the others leave with its result.
        reloadProjects()
    }

    /// True, with the reason in `roomError`, when `directory` belongs to a disconnected project.
    func refuseUnavailable(_ directory: String) -> Bool {
        let added = Self.storedExternalProjects().first { $0.contains(directory) && !$0.isAvailable }
        let folder = ExternalProject(path: ExternalProject.resolve(directory), volumeUUID: nil)
        guard let missing = added?.path ?? (folder.isAvailable ? nil : directory) else { return false }
        roomError = ProjectAvailabilityError.missingRoot(missing).errorDescription
        return true
    }

    private var projectsRootURL: URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: Preferences.projectsDirectory) ?? NSHomeDirectory())
    }

    private static func storedExternalProjects() -> [ExternalProject] {
        guard let data = UserDefaults.standard.data(forKey: Preferences.externalProjects) else { return [] }
        return (try? JSONDecoder().decode([ExternalProject].self, from: data)) ?? []
    }

    private func register(_ project: ExternalProject) {
        store(Self.storedExternalProjects().filter { $0.path != project.path } + [project])
    }

    private func store(_ external: [ExternalProject]) {
        // Encoding two strings per project cannot fail.
        UserDefaults.standard.set(try? JSONEncoder().encode(external), forKey: Preferences.externalProjects)
        externalProjectPaths = external.map(\.path)
    }

    /// Whether an open session works inside `path`.
    func hasOpenSession(in path: String) -> Bool {
        sessions.contains { session in
            let directory = session.summary.workingDirectory ?? session.workingDirectory
            return directory == path || directory.hasPrefix(path + "/")
        }
    }

    func newProject(in parent: String? = nil) {
        newProjectParent = parent
        presentedSheet = .newProject
    }

    func createProject(_ request: ProjectRequest) throws -> String {
        let directory = try ProjectCreator.create(request)
        // Listed at once, wherever it is; the entry goes when the scan finds the folder itself.
        let project = ExternalProject(folder: directory)
        register(project)
        unscannedCreations.insert(project.path)
        reloadProjects()
        return project.path
    }

    func startNewProjectSession(in directory: String, setup command: String?) throws {
        guard !refuseUnavailable(directory) else {
            throw LaunchFailure(roomError ?? "The project folder is unavailable.")
        }
        if canRunInActiveSession, let selected, roomAgent(of: selected) == nil {
            selected.runCommand(["cd \(Shell.quote(directory))", command].compactMap(\.self).joined(separator: " && "))
        } else {
            newSession(in: directory, command: command)
        }
    }

    // MARK: Events

    private func handle(_ event: SessionEvent, from session: TerminalSession) {
        // No banner for what the user is looking at right now.
        let isVisible = NSApp.isActive && selectedID == session.id
        switch event {
        case .attention(let message):
            recorder.addEvent(session, kind: "attention", detail: message)
            // A question already announced from the screen is not announced again by its bell.
            let isNew = attentionLedger.announce(session.id, at: Date())
            let agent = session.summary.agentInfos.first?.label ?? session.summary.activity ?? "A process"
            let display = label(for: session)
            let title = InterfaceLanguage.current.text("\(display.detail == nil ? "\(agent) in “\(session.displayName)”" : display.title) is waiting for you")
            if isNew { recordRemoteAttention(title: title, sessionID: session.id) }
            guard !isVisible, isNew || !approvals.contains(where: { $0.sessionID == session.id }) else { return }
            Notifier.shared.post(
                .attention,
                title: title,
                body: message ?? InterfaceLanguage.current.text("Your answer or confirmation is needed."),
                target: .session(session.id)
            )
        case .shell(let shellEvent):
            recorder.handle(shellEvent, in: session)
            watchForCrash(shellEvent, in: session, isVisible: isVisible)
            services.handle(shellEvent, in: session, isVisible: isVisible)
            return
        case .processExited(let process):
            recorder.recordExited(process, in: session)
            return
        case .agentFinishedTurn(let agent):
            recorder.addEvent(session, kind: "agent-finished", detail: agent.name ?? agent.label)
            guard !isVisible else { return }
            Notifier.shared.post(
                .agentFinished,
                title: InterfaceLanguage.current.text("\(label(for: session).title) has finished"),
                body: agent.name.map { InterfaceLanguage.current.text("\($0) — waiting for the next task.") }
                    ?? InterfaceLanguage.current.text("Waiting for the next task."),
                target: .session(session.id)
            )
        }
    }

    func recordRemoteAttention(title: String, sessionID: String) {
        notifyRemote(.attention, title: title, body: InterfaceLanguage.current.text("Your answer or confirmation is needed."),
                     target: .session(sessionID))
    }

    /// Adds to the feed an open phone app reads, and pushes to the phones that registered.
    /// Like `Notifier.post` on the Mac, it passes the user's switches for the phone.
    func notifyRemote(_ category: NotificationCategory, title: String, body: String, target: NotificationTarget) {
        guard Preferences.notificationSettings(for: .phone).allows(category) else { return }
        RemoteAccess.shared.push(remoteNotifications.append(title: title, body: body, target: target))
    }

    /// An agent that exits with an error, not because somebody stopped it.
    private func watchForCrash(_ event: ShellEvent, in session: TerminalSession, isVisible: Bool) {
        switch event {
        case .commandStarted(let command):
            if AgentFailure.startsAgent(command) { agentCommands.insert(session.id) }
        case .commandFinished(let code):
            guard agentCommands.remove(session.id) != nil, AgentFailure.isCrash(exitCode: code), !isVisible else { return }
            Notifier.shared.post(.agentFailure, title: InterfaceLanguage.current.text("\(label(for: session).title) stopped with an error"),
                                 body: InterfaceLanguage.current.text("The agent exited with code \(Int(code ?? 0))."), target: .session(session.id))
        case .directoryChanged, .ready:
            break
        }
    }

    func notifyFailure(of agent: RoomAgent, project: String, reason: String) {
        let projectName = URL(fileURLWithPath: project).lastPathComponent
        Notifier.shared.post(.agentFailure, title: InterfaceLanguage.current.text("\(role(id: agent.roleID)?.title ?? agent.name) could not resume · \(projectName)"),
                             body: reason, target: .project(project))
    }

    /// Warns when a subscription window of Claude, Codex or Gemini is nearly used up.
    private func checkUsageAlerts() async {
        guard Date().timeIntervalSince(usageCheckedAt) >= 30 else { return }
        let alerts = Preferences.notificationSettings(for: .mac).allows(.usageLimit)
        let providers = Set(rooms.values.flatMap { roster in
            roster.agents.compactMap { TaskQuotaProvider(presetID: $0.presetID) }
        })
        guard alerts || !providers.isEmpty else { return }
        usageCheckedAt = Date()
        let quotas = await SidebarQuota.load(claude: alerts || providers.contains(.claude),
                                             codex: alerts || providers.contains(.codex))
        taskQuotaReadings[.claude] = quotas.claude
        taskQuotaReadings[.codex] = quotas.codex
        // While switched off nothing is marked as warned, so switching on still tells.
        guard alerts else { return }
        let threshold = UserDefaults.standard.integer(forKey: Preferences.notifyUsageThreshold)
        let readings = [("Claude", quotas.claude), ("Codex", quotas.codex), ("Gemini", SidebarQuota.gemini(in: sessions))]
        for (name, quota) in readings {
            for window in quota?.windows ?? [] {
                guard usageAlerts.shouldWarn("\(name):\(window.label)", usedPercent: window.used, resetsAt: window.reset,
                                             threshold: threshold, at: Date()) else { continue }
                let reset = window.reset.map { " Resets \(Format.dateTime($0))." } ?? ""
                Notifier.shared.post(.usageLimit, title: "\(name) usage limit: \(window.label)",
                                     body: "\(Int(window.used))% used.\(reset)", target: nil)
            }
        }
    }

    private func checkBudget(_ session: TerminalSession) {
        let budget = UserDefaults.standard.double(forKey: Preferences.sessionBudgetUSD)
        guard budget > 0, let cost = session.agentCostUSD, cost >= budget, !overBudget.contains(session.id) else { return }
        overBudget.insert(session.id)
        recorder.addEvent(session, kind: "budget", detail: String(format: "$%.2f", cost))
        Notifier.shared.post(
            .budget,
            title: "Session budget of “\(session.displayName)” exceeded",
            body: String(format: "Spent ≈ $%.2f at API prices with a budget of $%.2f.", cost, budget),
            target: .session(session.id)
        )
    }

    /// Closes one pane right away when only the shell is running, otherwise asks first.
    func requestClose(_ session: TerminalSession) {
        request(PendingTermination(session: session, kind: .closeSession))
    }

    /// Closes every pane of the tab.
    func requestCloseTab(_ tab: TerminalSession) {
        request(PendingTermination(session: tab, kind: .closeSession, sessions: panes(ofTab: tab.tabID)))
    }

    private func request(_ termination: PendingTermination) {
        if termination.sessions.allSatisfy({ $0.summary.jobs.isEmpty }) {
            perform(termination)
        } else {
            pendingTermination = termination
        }
    }

    func requestCloseSelected() {
        if let selected { requestClose(selected) }
    }

    func requestStopJobs(_ session: TerminalSession) {
        guard !session.summary.jobs.isEmpty else { return }
        pendingTermination = PendingTermination(session: session, kind: .stopJobs)
    }

    func requestStopJobs(inTab tab: TerminalSession) {
        let panes = panes(ofTab: tab.tabID).filter { !$0.summary.jobs.isEmpty }
        guard !panes.isEmpty else { return }
        pendingTermination = PendingTermination(session: tab, kind: .stopJobs, sessions: panes)
    }

    func perform(_ termination: PendingTermination) {
        pendingTermination = nil
        for session in termination.sessions {
            switch termination.kind {
            case .closeSession:
                session.onExit = nil
                remove(session)
                Task {
                    await recorder.sessionEnded(session)
                    reloadHistory()
                    await terminate(session, includingShell: true)
                }
            case .stopJobs:
                // Stopped on purpose, even if it takes SIGKILL.
                agentCommands.remove(session.id)
                Task { await terminate(session, includingShell: false) }
            }
        }
    }

    /// Terminates every session and everything in it; used when quitting.
    func terminateAll() async {
        for session in sessions {
            await recorder.sessionEnded(session)
        }
        await withTaskGroup(of: Void.self) { group in
            for session in sessions {
                session.onExit = nil
                group.addTask { await self.terminate(session, includingShell: true) }
            }
        }
    }

    /// SIGHUP to the shell, SIGTERM to everything else in the session (including detached
    /// jobs), SIGKILL after a grace period to whatever is left.
    @discardableResult
    private func terminate(_ session: TerminalSession, includingShell: Bool) async -> [ProcessIdentity] {
        guard let shell = session.shellPID else { return [] }
        // A stopped process cannot handle the request to quit.
        thaw(session)
        var members = await monitor.members(shell: shell, sid: session.id)
        if services.owns(sessionID: session.id) {
            await interrupt(session, members.filter { $0.pid != shell })
        }
        if includingShell {
            session.hangUp()
        } else {
            members.removeAll { $0.pid == shell }
        }
        let survivors = await ProcessSignaler.terminate(members)
        if !survivors.isEmpty {
            // Typically processes started with sudo. Surfaced in history/notifications later.
            NSLog("ashTerm: %d process(es) of session %@ survived termination: %@",
                  survivors.count, session.id, survivors.map { String($0.pid) }.joined(separator: ", "))
        }
        return survivors
    }

    /// Presses Ctrl-C and waits: dev servers and `docker compose` clean up after it, while a
    /// quick SIGKILL would leave containers and child processes behind.
    private func interrupt(_ session: TerminalSession, _ jobs: [ProcessIdentity]) async {
        guard jobs.contains(where: ProcessSignaler.isAlive) else { return }
        session.press("\u{3}")
        let deadline = ContinuousClock.now + .seconds(12)
        while ContinuousClock.now < deadline, jobs.contains(where: ProcessSignaler.isAlive) {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Ends what runs in the session and keeps its shell, without asking.
    func stopJobs(of session: TerminalSession) async {
        await terminate(session, includingShell: false)
    }

    func membersOf(_ session: TerminalSession) async -> [ProcessIdentity] {
        guard let shell = session.shellPID else { return [] }
        return await monitor.members(shell: shell, sid: session.id)
    }

    private func handleSpawn(_ process: SpawnedProcess) {
        guard let session = sessions.first(where: { $0.shellPID == process.root }) else { return }
        session.recordSpawn(process)
    }

    private func remove(_ session: TerminalSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        if let shell = session.shellPID { spawnWatcher.forget(root: shell) }
        let tabID = session.tabID
        let tabIndex = tabs.firstIndex { $0.id == tabID }
        sessions.remove(at: index)
        services.sessionClosed(session.id)
        lastFocused[tabID] = nil

        if let remaining = layouts[tabID]?.removing(session.id) {
            // A pane closed and the tab lives on. If it was the tab's first pane, the next one
            // takes over the tab ID so the sidebar row stays.
            let newTabID = remaining.paneIDs[0]
            for pane in sessions where pane.tabID == tabID { pane.tabID = newTabID }
            layouts[tabID] = nil
            layouts[newTabID] = remaining
            if selectedID == session.id { selectedID = remaining.paneIDs.first }
            return
        }

        layouts[tabID] = nil
        if selectedID == session.id {
            let remainingTabs = tabs
            if remainingTabs.isEmpty {
                selectedID = nil
            } else {
                let next = remainingTabs[min(tabIndex ?? 0, remainingTabs.count - 1)]
                sidebarSelection = next.id
            }
        }
    }

    // MARK: Control socket

    private func startControlServer() {
        let server = ControlServer { [weak self] request in
            self?.handle(request) ?? ControlResponse(ok: false, message: "ashTerm is quitting")
        }
        do {
            try server.start()
            controlServer = server
        } catch {
            NSLog("ashTerm: control socket unavailable: %@", String(describing: error))
        }
    }

    func stopControlServer() {
        controlServer?.stop()
        RemoteAccess.shared.stop()
    }

    /// Requests from the `ashterm` CLI running inside a session.
    private func handle(_ request: ControlRequest) -> ControlResponse {
        guard let session = sessions.first(where: { $0.id == request.sessionID }) else {
            return ControlResponse(ok: false, message: "session \(request.sessionID) not found")
        }
        switch request.command {
        case .msg, .team, .inbox, .vote, .status, .rooms, .tasks, .memory, .launch, .pause, .resume:
            return handleRoom(request)
        case .notify:
            session.notify(request.text)
            return ControlResponse(ok: true)
        case .name:
            session.customName = request.text.isEmpty ? nil : request.text
            return ControlResponse(ok: true)
        case .run:
            let directory = request.directory ?? session.summary.workingDirectory ?? session.workingDirectory
            if request.split {
                selectedID = session.id
                split(.sideBySide)
                selected?.runCommand(request.text)
            } else {
                newSession(in: directory, command: request.text)
            }
            return ControlResponse(ok: true)
        }
    }

    // MARK: History

    func reloadHistory() {
        let search = historySearch
        Task {
            let sessions = (try? await recorder.store?.sessions(limit: 500, search: search, endedOnly: true)) ?? []
            if search == historySearch { history = sessions }
        }
    }

    /// Opens a new session where a past one worked, optionally running `command` there.
    func reopen(_ session: HistorySession, resuming agentSessionID: String? = nil) {
        let exists = FileManager.default.fileExists(atPath: session.directory)
        let directory = exists ? session.directory : NSHomeDirectory()
        // Only Claude Code conversations are resumed from History. The command carries the folder
        // rule, and a hook repeats it on resume, where the recorded system prompt would hide it.
        let command = agentSessionID.map {
            AgentCatalog.defaultPreset.command(prompt: nil, workingDirectory: directory) + " --resume " + Shell.quote($0)
        }
        newSession(in: directory, command: command)
    }

    func deleteHistory(_ session: HistorySession) {
        Task {
            if let path = try? await recorder.store?.deleteSession(id: session.id) {
                try? FileManager.default.removeItem(atPath: path)
            }
            if selectedID == session.id { selectedID = sessions.first?.id }
            reloadHistory()
        }
    }

    /// Deletes every closed session and its saved output. Open sessions are not touched.
    func clearHistory() {
        Task {
            await recorder.drain()
            for path in (try? await recorder.store?.deleteAllEndedSessions()) ?? [] {
                try? FileManager.default.removeItem(atPath: path)
            }
            if selectedHistory != nil { selectedID = sessions.first?.id }
            reloadHistory()
        }
    }

    @ObservationIgnored private var todaySpendCheckedAt = Date.distantPast

    /// Today's spend from the database (closed and flushed sessions), at most every 30 s.
    private func refreshTodaySpend() async {
        guard Date().timeIntervalSince(todaySpendCheckedAt) > 30, let store = recorder.store else { return }
        todaySpendCheckedAt = Date()
        let today = Calendar.current.startOfDay(for: Date())
        let month = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
        let directories = rooms.reduce(into: [String: [String]]()) { result, room in
            result[room.key] = [room.key] + room.value.agents.map(\.directory)
        }
        // Earlier records too: a resumed conversation repeats what it cost before.
        guard let records = try? await store.usage(from: .distantPast, to: Date().addingTimeInterval(60)) else { return }
        let spent = await Task.detached(priority: .utility) {
            let history = ProjectSpend.History(records)
            let projects = directories.compactMap { project, folders -> (String, Double, Double)? in
                guard let budget = ProjectState.load(project: project).monthlyBudgetUSD else { return nil }
                return (project, history.spend(directories: folders, since: month).totalUSD, budget)
            }
            return (today: history.spend(directories: nil, since: today).totalUSD, projects: projects)
        }.value
        todaySpendUSD = spent.today
        for (project, amount, budget) in spent.projects where rooms[project] != nil {
            checkLimit(project: project, key: "monthly:\(month.timeIntervalSince1970):\(project)",
                       amount: amount, budget: budget)
        }

        let budget = UserDefaults.standard.double(forKey: Preferences.dailyBudgetUSD)
        guard budget > 0, todaySpendUSD >= budget, dailyBudgetWarnedOn != today else { return }
        dailyBudgetWarnedOn = today
        Notifier.shared.post(
            .budget,
            title: "Daily budget exceeded",
            body: String(format: "Today agents spent ≈ $%.2f at API prices with a budget of $%.2f.", todaySpendUSD, budget),
            target: .report
        )
    }

    // MARK: Navigation

    /// Shows what a clicked notification is about. What has been closed or removed since stays closed.
    func open(_ target: NotificationTarget) {
        // Another window, such as Settings, may be in front, or the main one in the Dock.
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        let tab: ProjectTab
        switch target.kind {
        case .session:
            if let id = target.id, sessions.contains(where: { $0.id == id }) { selectedID = id }
            return
        case .report:
            wantsReport = true
            return
        case .project: tab = .overview
        case .task: tab = .tasks
        case .chat: tab = .chat
        }
        guard let project = target.project else { return }
        guard rooms[project] != nil else {
            pendingTarget = target
            return
        }
        UserDefaults.standard.set(tab.rawValue, forKey: ProjectTab.key)
        revealedTask = target.kind == .task ? target.id : nil
        selectedID = project
    }

    func select(index: Int) {
        let tabs = tabs
        guard tabs.indices.contains(index) else { return }
        sidebarSelection = tabs[index].id
    }

    func selectNext(offset: Int) {
        let tabs = tabs
        guard !tabs.isEmpty else { return }
        let current = tabs.firstIndex { $0.id == selected?.tabID } ?? 0
        sidebarSelection = tabs[(current + offset + tabs.count) % tabs.count].id
    }

    // MARK: Monitoring

    private func startMonitoring() {
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                var shells: [Int32: String] = [:]
                for session in sessions {
                    if let pid = session.shellPID, session.isRunning { shells[pid] = session.id }
                }
                let sampledAt = ContinuousClock.now
                let summaries = await monitor.sample(shells: shells)
                for session in sessions {
                    if let summary = summaries[session.id] {
                        accountForUsage(session, summary: summary)
                        session.record(summary, sampledAt: sampledAt)
                        recorder.record(session)
                        checkBudget(session)
                    }
                }
                deliverNotes()
                await refreshTodaySpend()
                await checkUsageAlerts()
                rememberConversations()
                refreshApprovals()
                checkFallbacks()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

enum TaskMeter {
    static func reached(_ amount: Double, limit: Double) -> Bool {
        limit.isFinite && limit > 0 && amount >= limit
    }
}

extension SessionStore {
    /// Books what each room agent used since the last sample, with or without a task.
    private func accountForUsage(_ session: TerminalSession, summary: SessionSummary) {
        guard !summary.agentInfos.isEmpty, let (agent, project) = roomAgent(of: session),
              let roster = rooms[project] else { return }
        let ids = meteredTasks[project]?[agent.id] ?? []
        let defaults = UserDefaults.standard
        let key = AgentUsageLedger.key(project)
        var ledger = usageLedgers[project] ?? AgentUsageLedger(data: defaults.data(forKey: key))
        var charges: [String: Double] = [:]
        var changed = false
        // An empty reading may be a transcript not read yet: as a starting point it would later
        // charge a resumed conversation in full. New ones are told apart by their timestamp.
        for info in summary.agentInfos where info.usage.total > 0 {
            let added = ledger.record(conversation: info.label + ":" + info.id, usage: info.usage, costUSD: info.costUSD,
                                      billing: info.billing, agentID: agent.id, name: agent.name,
                                      roomID: roster.roomID(of: agent), taskIDs: ids,
                                      firstUsageAt: info.firstUsageAt, sessionStartedAt: session.startedAt)
            changed = changed || !added.isEmpty
            charges.merge(added, uniquingKeysWith: +)
        }
        usageLedgers[project] = ledger
        // Setting nil would erase what is stored, so a failed encoding keeps the old value.
        if changed, let data = ledger.data { defaults.set(data, forKey: key) }

        // Task budgets are about money: a subscription or local agent has nothing to add.
        let billsByAPI = summary.agentInfos.contains { $0.billing == .api }
        // A subtask spends its parents' budgets too.
        let tree = taskBudgetTrees[project] ?? TaskBudgetTree(tasks: [])
        let shares = Dictionary(uniqueKeysWithValues: ids.map { ($0, charges[$0] ?? 0) })
        for (id, charge) in tree.inclusive(shares) {
            let key = TaskBudgetTree.spendKey(project, id)
            let amount = defaults.double(forKey: key) + charge
            if charge > 0 || (billsByAPI && defaults.object(forKey: key) == nil) { defaults.set(amount, forKey: key) }
            checkLimit(project: project, key: key, amount: amount,
                       budget: defaults.double(forKey: TaskBudgetTree.limitKey(project, id)), agent: agent, taskID: id)
        }
        checkTokenBudget(of: agent, project: project, taskIDs: ids, ledger: ledger)
    }

    /// The role's own limit: tokens one agent may spend on one task.
    private func checkTokenBudget(of agent: RoomAgent, project: String, taskIDs: [String], ledger: AgentUsageLedger) {
        guard let limit = role(id: agent.roleID)?.tokenBudget, limit > 0 else { return }
        for id in taskIDs {
            let used = ledger.rows(taskID: id).first { $0.id == agent.id }?.tokens ?? 0
            checkLimit(project: project, key: "taskTokens:\(project):\(id):\(agent.id)", amount: Double(used),
                       budget: Double(limit), agent: agent, taskID: id, inTokens: true)
        }
    }

    private func checkLimit(project: String, key: String, amount: Double, budget: Double,
                            agent: RoomAgent? = nil, taskID: String? = nil, inTokens: Bool = false) {
        guard TaskMeter.reached(amount, limit: budget) else {
            warnedLimits[key] = nil
            return
        }
        guard warnedLimits[key] != budget else { return }
        warnedLimits[key] = budget
        if UserDefaults.standard.bool(forKey: "pauseOnBudget:" + project) {
            if let agent { setPaused(true, agent: agent, project: project) }
            else { setPaused(true, project: project) }
        }
        let name = URL(fileURLWithPath: project).lastPathComponent
        let spent = inTokens
            ? "\(agent?.name ?? "Agent") used \(Format.tokens(Int(amount))) of \(Format.tokens(Int(budget))) tokens its role allows per task."
            : "Estimated \(Format.dollars(amount)) of \(Format.dollars(budget)) at API rates."
        Notifier.shared.post(.budget, title: taskID.map { "Task \($0) reached its \(inTokens ? "token " : "")budget" } ?? "Monthly project budget reached",
                             body: "\(name) · \(spent)",
                             target: taskID.map { .task($0, project: project) } ?? .project(project))
    }
}
