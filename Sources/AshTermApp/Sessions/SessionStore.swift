import AppKit
import AshCore
import Foundation
import Observation

/// A destructive action waiting for the user's confirmation.
struct PendingTermination: Identifiable {
    enum Kind {
        /// Close the session and terminate everything it started.
        case closeSession
        /// Terminate everything the session started, keep the shell.
        case stopJobs
    }

    let id = UUID()
    let session: TerminalSession
    let kind: Kind
}

/// A session to reopen at the next launch.
struct RestorableSession: Codable {
    static let defaultsKey = "restorableSessions"
    let directory: String
    let outputPath: String?
    let closedAt: Date
}

enum StoreSheet: String, Identifiable {
    case launchAgent
    case newProject
    var id: String { rawValue }
}

@MainActor @Observable
final class SessionStore {
    private(set) var sessions: [TerminalSession] = []
    var selectedID: TerminalSession.ID?
    var isInspectorPresented = true
    var pendingTermination: PendingTermination?
    var presentedSheet: StoreSheet?
    /// Closed sessions, most recent first, filtered by `historySearch`.
    private(set) var history: [HistorySession] = []
    var historySearch = "" { didSet { reloadHistory() } }
    /// Agent spending today across all sessions, refreshed periodically.
    private(set) var todaySpendUSD: Double = 0
    @ObservationIgnored let recorder = HistoryRecorder()
    @ObservationIgnored private var dailyBudgetWarnedOn: Date?
    /// Sessions already warned about exceeding the budget.
    private(set) var overBudget: Set<TerminalSession.ID> = []

    @ObservationIgnored private let monitor = SessionMonitor()
    @ObservationIgnored private var monitorTask: Task<Void, Never>?

    var selected: TerminalSession? {
        sessions.first { $0.id == selectedID }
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
        ShellIntegration.install()
        Notifier.shared.setUp()
        Notifier.shared.onOpenSession = { [weak self] id in
            if self?.sessions.contains(where: { $0.id == id }) == true { self?.selectedID = id }
        }
        let restored = restoreSessions()
        // `open -a ashTerm --env ASHTERM_INITIAL_COMMAND='…'` runs a command in a session of its own.
        let initialCommand = ProcessInfo.processInfo.environment["ASHTERM_INITIAL_COMMAND"]
        if !restored || initialCommand != nil {
            newSession(command: initialCommand)
        }
        startMonitoring()
        Task {
            await recorder.prepare(openIDs: Set(sessions.map(\.id)))
            reloadHistory()
        }
    }

    // MARK: Lifecycle

    @discardableResult
    func newSession(in directory: String? = nil, command: String? = nil,
                    restoredOutput: (text: String, date: Date)? = nil) -> TerminalSession {
        let session = TerminalSession(workingDirectory: directory ?? NSHomeDirectory(), initialCommand: command,
                                      restoredOutput: restoredOutput)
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
        sessions.append(session)
        selectedID = session.id
        session.start()
        recorder.sessionStarted(session)
        return session
    }

    /// New session next to the current one, in its directory.
    func newSessionFromCurrent() {
        let directory = selected.map { $0.summary.workingDirectory ?? $0.workingDirectory }
        newSession(in: directory)
    }

    var currentDirectory: String {
        selected.map { $0.summary.workingDirectory ?? $0.workingDirectory } ?? NSHomeDirectory()
    }

    /// Starts an agent in a new session (or the current one) in `directory`.
    func launch(_ preset: AgentPreset, in directory: String? = nil, prompt: String? = nil, inCurrentSession: Bool = false) {
        let directory = directory ?? currentDirectory
        let command = preset.command(prompt: prompt)
        RecentProjects.add(directory)
        if inCurrentSession, let selected, selected.isRunning {
            let current = selected.summary.workingDirectory ?? selected.workingDirectory
            selected.runCommand(current == directory ? command : "cd \(Shell.quote(directory)) && \(command)")
        } else {
            newSession(in: directory, command: command)
        }
    }

    func createProject(_ request: ProjectRequest) throws {
        let (directory, command) = try ProjectCreator.create(request)
        UserDefaults.standard.set(request.parentDirectory, forKey: Preferences.projectsDirectory)
        newSession(in: directory, command: command)
    }

    // MARK: Events

    private func handle(_ event: SessionEvent, from session: TerminalSession) {
        // No banner for what the user is looking at right now.
        let isVisible = NSApp.isActive && selectedID == session.id
        let defaults = UserDefaults.standard
        switch event {
        case .attention(let message):
            recorder.addEvent(session, kind: "attention", detail: message)
            guard !isVisible, defaults.bool(forKey: Preferences.notifyAttention) else { return }
            let agent = session.summary.agentInfos.first?.label ?? session.summary.activity ?? "Процесс"
            Notifier.shared.post(
                title: "\(agent) в «\(session.displayName)» ждёт вас",
                body: message ?? "Нужен ваш ответ или подтверждение.",
                sessionID: session.id
            )
        case .shell(let shellEvent):
            recorder.handle(shellEvent, in: session)
            return
        case .agentFinishedTurn(let agent):
            recorder.addEvent(session, kind: "agent-finished", detail: agent.name ?? agent.label)
            guard !isVisible, defaults.bool(forKey: Preferences.notifyAgentFinished) else { return }
            Notifier.shared.post(
                title: "\(agent.label) в «\(session.displayName)» закончил",
                body: agent.name.map { "\($0) — ждёт следующего задания." } ?? "Ждёт следующего задания.",
                sessionID: session.id
            )
        }
    }

    private func checkBudget(_ session: TerminalSession) {
        let budget = UserDefaults.standard.double(forKey: Preferences.sessionBudgetUSD)
        guard budget > 0, let cost = session.agentCostUSD, cost >= budget, !overBudget.contains(session.id) else { return }
        overBudget.insert(session.id)
        recorder.addEvent(session, kind: "budget", detail: String(format: "$%.2f", cost))
        Notifier.shared.post(
            title: "Бюджет сессии «\(session.displayName)» превышен",
            body: String(format: "Потрачено ≈ $%.2f по API-ценам при бюджете $%.2f.", cost, budget),
            sessionID: session.id
        )
    }

    /// Closes right away when only the shell is running, otherwise asks first.
    func requestClose(_ session: TerminalSession) {
        if session.summary.jobs.isEmpty {
            perform(PendingTermination(session: session, kind: .closeSession))
        } else {
            pendingTermination = PendingTermination(session: session, kind: .closeSession)
        }
    }

    func requestCloseSelected() {
        if let selected { requestClose(selected) }
    }

    func requestStopJobs(_ session: TerminalSession) {
        guard !session.summary.jobs.isEmpty else { return }
        pendingTermination = PendingTermination(session: session, kind: .stopJobs)
    }

    func perform(_ termination: PendingTermination) {
        pendingTermination = nil
        let session = termination.session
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
            Task { await terminate(session, includingShell: false) }
        }
    }

    /// Terminates every session and everything in it; used when quitting.
    func terminateAll() async {
        var restorable: [RestorableSession] = []
        for session in sessions {
            let output = await recorder.sessionEnded(session)
            restorable.append(RestorableSession(directory: session.summary.workingDirectory ?? session.workingDirectory,
                                                outputPath: output, closedAt: Date()))
        }
        if UserDefaults.standard.bool(forKey: Preferences.restoreSessions),
           let data = try? JSONEncoder().encode(restorable) {
            UserDefaults.standard.set(data, forKey: RestorableSession.defaultsKey)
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
        var members = await monitor.members(shell: shell, sid: session.id)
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

    private func remove(_ session: TerminalSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions.remove(at: index)
        if selectedID == session.id {
            selectedID = sessions.isEmpty ? nil : sessions[min(index, sessions.count - 1)].id
        }
    }

    // MARK: Restoring

    /// Reopens the sessions that were open when ashTerm last quit.
    /// - Returns: whether anything was restored.
    private func restoreSessions() -> Bool {
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: RestorableSession.defaultsKey) }
        guard defaults.bool(forKey: Preferences.restoreSessions),
              let data = defaults.data(forKey: RestorableSession.defaultsKey),
              let saved = try? JSONDecoder().decode([RestorableSession].self, from: data), !saved.isEmpty
        else { return false }
        for item in saved {
            let directory = FileManager.default.fileExists(atPath: item.directory) ? item.directory : NSHomeDirectory()
            let output = item.outputPath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            newSession(in: directory, restoredOutput: output.map { ($0, item.closedAt) })
        }
        selectedID = sessions.first?.id
        return true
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
    func reopen(_ session: HistorySession, command: String? = nil) {
        let exists = FileManager.default.fileExists(atPath: session.directory)
        newSession(in: exists ? session.directory : NSHomeDirectory(), command: command)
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

    @ObservationIgnored private var todaySpendCheckedAt = Date.distantPast

    /// Today's spend from the database (closed and flushed sessions), at most every 30 s.
    private func refreshTodaySpend() async {
        guard Date().timeIntervalSince(todaySpendCheckedAt) > 30, let store = recorder.store else { return }
        todaySpendCheckedAt = Date()
        let start = Calendar.current.startOfDay(for: Date())
        let records = (try? await store.usage(from: start, to: Date().addingTimeInterval(60))) ?? []
        todaySpendUSD = records.reduce(0) { $0 + ($1.agent.costUSD ?? 0) }

        let budget = UserDefaults.standard.double(forKey: Preferences.dailyBudgetUSD)
        let today = Calendar.current.startOfDay(for: Date())
        guard budget > 0, todaySpendUSD >= budget, dailyBudgetWarnedOn != today else { return }
        dailyBudgetWarnedOn = today
        Notifier.shared.post(
            title: "Дневной бюджет превышен",
            body: String(format: "Сегодня агенты потратили ≈ $%.2f по API-ценам при бюджете $%.2f.", todaySpendUSD, budget),
            sessionID: selectedID ?? ""
        )
    }

    // MARK: Navigation

    func select(index: Int) {
        guard sessions.indices.contains(index) else { return }
        selectedID = sessions[index].id
    }

    func selectNext(offset: Int) {
        guard !sessions.isEmpty else { return }
        let current = sessions.firstIndex { $0.id == selectedID } ?? 0
        selectedID = sessions[(current + offset + sessions.count) % sessions.count].id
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
                let summaries = await monitor.sample(shells: shells)
                for session in sessions {
                    if let summary = summaries[session.id] {
                        session.record(summary)
                        recorder.record(session)
                        checkBudget(session)
                    }
                }
                await refreshTodaySpend()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
