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

@MainActor @Observable
final class SessionStore {
    private(set) var sessions: [TerminalSession] = []
    var selectedID: TerminalSession.ID?
    var isInspectorPresented = true
    var pendingTermination: PendingTermination?

    @ObservationIgnored private let monitor = SessionMonitor()
    @ObservationIgnored private var monitorTask: Task<Void, Never>?

    var selected: TerminalSession? {
        sessions.first { $0.id == selectedID }
    }

    /// Sessions running anything besides their shell.
    var busySessions: [TerminalSession] {
        sessions.filter { !$0.summary.jobs.isEmpty }
    }

    init() {
        newSession()
        startMonitoring()
    }

    // MARK: Lifecycle

    @discardableResult
    func newSession(in directory: String? = nil) -> TerminalSession {
        let session = TerminalSession(workingDirectory: directory ?? NSHomeDirectory())
        session.onExit = { [weak self] session in
            // Like Terminal.app: a shell that exits closes its tab.
            self?.remove(session)
        }
        sessions.append(session)
        selectedID = session.id
        session.start()
        return session
    }

    /// New session next to the current one, in its directory.
    func newSessionFromCurrent() {
        let directory = selected.map { $0.summary.workingDirectory ?? $0.workingDirectory }
        newSession(in: directory)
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
            Task { await terminate(session, includingShell: true) }
        case .stopJobs:
            Task { await terminate(session, includingShell: false) }
        }
    }

    /// Terminates every session and everything in it; used when quitting.
    func terminateAll() async {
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
                    if let summary = summaries[session.id] { session.record(summary) }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
