import AppKit
import Foundation
import Observation

@MainActor @Observable
final class SessionStore {
    private(set) var sessions: [TerminalSession] = []
    var selectedID: TerminalSession.ID?
    var isInspectorPresented = true

    @ObservationIgnored private let monitor = SessionMonitor()
    @ObservationIgnored private var monitorTask: Task<Void, Never>?

    var selected: TerminalSession? {
        sessions.first { $0.id == selectedID }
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

    func close(_ session: TerminalSession) {
        session.onExit = nil
        session.hangUp()
        remove(session)
    }

    func closeSelected() {
        if let selected { close(selected) }
    }

    func hangUpAll() {
        for session in sessions {
            session.onExit = nil
            session.hangUp()
        }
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
                    if let summary = summaries[session.id], summary != session.summary {
                        session.summary = summary
                    }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
