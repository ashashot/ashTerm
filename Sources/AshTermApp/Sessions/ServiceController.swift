import AppKit
import AshCore
import Foundation
import Observation

/// Starts, stops and watches the local services of projects. Every service runs in a session of
/// its own, so its output, processes and history are those of any other session.
@MainActor @Observable
final class ServiceController {
    struct Key: Hashable {
        let project: String
        let id: String
    }

    private struct Entry {
        let service: ProjectService
        let sessionID: TerminalSession.ID
        var run = ServiceRun()
        /// zsh reports commands and exit codes; for other shells the process list has to do.
        var shellReports = false
    }

    private(set) var services: [String: [ProjectService]] = [:]
    /// Services that have been started in this run of ashTerm; the others are stopped.
    private(set) var states: [Key: ServiceRun.State] = [:]
    /// The last failure to read, save or start, by project.
    var errors: [String: String] = [:]
    /// Local domains by the port behind them, e.g. 8100 → https://shop.local.
    private(set) var domains: [Int: URL] = [:]
    @ObservationIgnored private var domainsCheckedAt = Date.distantPast
    private var answeringPorts: Set<Int> = []
    private var entries: [Key: Entry] = [:]
    @ObservationIgnored private weak var store: SessionStore?

    func attach(_ store: SessionStore) { self.store = store }

    // MARK: Reading

    func state(of service: ProjectService, in project: String) -> ServiceRun.State {
        states[Key(project: project, id: service.id)] ?? .stopped
    }

    /// The session with the output of the last start, while it is open.
    func session(of service: ProjectService, in project: String) -> TerminalSession? {
        guard let id = entries[Key(project: project, id: service.id)]?.sessionID else { return nil }
        return store?.sessions.first { $0.id == id }
    }

    func startedAt(_ service: ProjectService, in project: String) -> Date? {
        entries[Key(project: project, id: service.id)]?.run.startedAt
    }

    /// The service is not running here, yet something answers on its port.
    func isPortTaken(_ service: ProjectService, in project: String) -> Bool {
        guard let port = service.port, !state(of: service, in: project).isLive else { return false }
        return answeringPorts.contains(port)
    }

    /// Ports to open in a browser: the configured one, or those the service listens on.
    func openPorts(_ service: ProjectService, in project: String) -> [Int] {
        guard state(of: service, in: project).isLive else { return [] }
        if let port = service.port { return answeringPorts.contains(port) ? [port] : [] }
        return session(of: service, in: project)?.summary.ports.map(Int.init) ?? []
    }

    /// Whether the session was opened for a service.
    func owns(sessionID: TerminalSession.ID) -> Bool {
        entries.values.contains { $0.sessionID == sessionID }
    }

    func runningCount(in project: String) -> Int {
        (services[project] ?? []).count { state(of: $0, in: project) == .running }
    }

    /// Reads the list again, since agents and git may change it, and checks the ports.
    func refresh(_ project: String) async {
        let loaded = await Task.detached(priority: .utility) {
            Result { try ProjectServiceStore.load(project: project) }
        }.value
        switch loaded {
        case .success(let list): if services[project] != list { services[project] = list }
        case .failure(let error): report(error, project: project)
        }
        let ports = Set((services[project] ?? []).compactMap(\.port) + entries.values.compactMap(\.service.port))
        let answering = await Task.detached(priority: .utility) { ports.filter(PortProbe.answers) }.value
        if answering != answeringPorts { answeringPorts = answering }
        for key in entries.keys {
            followProcesses(of: key)
            update(key)
        }
        await refreshDomains()
    }

    /// Domains change rarely, and Caddy logs every request, so it is not asked at each refresh.
    private func refreshDomains() async {
        guard states.values.contains(where: \.isLive), Date().timeIntervalSince(domainsCheckedAt) > 30 else { return }
        domainsCheckedAt = Date()
        let loaded = await LocalDomains.load()
        if domains != loaded { domains = loaded }
    }

    // MARK: Editing

    func save(_ service: ProjectService, project: String) throws {
        try ProjectServiceStore.save(service, project: project)
        services[project] = try ProjectServiceStore.load(project: project)
        errors[project] = nil
    }

    /// Stops the service if it runs and takes it off the list.
    func remove(_ service: ProjectService, project: String) async {
        await stop(service, in: project)
        do {
            try ProjectServiceStore.remove(id: service.id, project: project)
            services[project] = try ProjectServiceStore.load(project: project)
        } catch {
            report(error, project: project)
        }
    }

    // MARK: Running

    func start(_ service: ProjectService, in project: String) {
        let key = Key(project: project, id: service.id)
        guard let store, !state(of: service, in: project).isLive else { return }
        let directory: String
        do {
            try ProjectAvailability.requireRoot(project)
            directory = try service.validated(in: project).directory(in: project)
        } catch {
            report(error, project: project)
            return
        }
        errors[project] = nil
        // The user stays where they are; opening and closing sessions moves the selection.
        let shown = store.selectedID
        let previous = session(of: service, in: project)
        let session = TerminalSession(workingDirectory: directory, initialCommand: service.command)
        session.customName = "\(service.name) · \(URL(fileURLWithPath: project).lastPathComponent)"
        entries[key] = Entry(service: service, sessionID: session.id)
        // Whatever answered before says nothing about this start.
        if let port = service.port { answeringPorts.remove(port) }
        store.openSession(session)
        // The ended run's terminal goes to History, unless it is being used for something else.
        if let previous, previous.summary.jobs.isEmpty {
            store.perform(PendingTermination(session: previous, kind: .closeSession))
            store.selectedID = shown == previous.id ? session.id : shown
        } else {
            store.selectedID = shown
        }
        if !session.isRunning { entries[key]?.run.ended(exitCode: nil) }
        update(key)
    }

    func stop(_ service: ProjectService, in project: String) async {
        let key = Key(project: project, id: service.id)
        guard let store, let entry = entries[key], states[key]?.isLive == true, states[key] != .stopping else { return }
        entries[key]?.run.requestStop()
        update(key)
        if let session = store.sessions.first(where: { $0.id == entry.sessionID }) {
            if entry.run.hasLaunched {
                await store.stopJobs(of: session)
            } else {
                // The command is still waiting for the shell to load; without the shell it never runs.
                let shown = store.selectedID
                store.perform(PendingTermination(session: session, kind: .closeSession))
                if shown != session.id { store.selectedID = shown }
            }
        }
        // Another start may have replaced the entry meanwhile.
        guard entries[key]?.sessionID == entry.sessionID else { return }
        entries[key]?.run.ended(exitCode: nil)
        update(key)
    }

    func restart(_ service: ProjectService, in project: String) async {
        await stop(service, in: project)
        // The command may have been edited while it was stopping.
        let current = services[project]?.first { $0.id == service.id } ?? service
        start(current, in: project)
    }

    func startAll(in project: String) {
        for service in services[project] ?? [] where !isPortTaken(service, in: project) {
            start(service, in: project)
        }
    }

    func stopAll(in project: String) async {
        await withTaskGroup(of: Void.self) { group in
            for service in services[project] ?? [] {
                group.addTask { await self.stop(service, in: project) }
            }
        }
    }

    // MARK: Events

    /// What the shell of a service's session reports.
    func handle(_ event: ShellEvent, in session: TerminalSession, isVisible: Bool) {
        guard let key = entries.first(where: { $0.value.sessionID == session.id })?.key, var entry = entries[key] else { return }
        entry.shellReports = true
        var failed: Int?
        switch event {
        case .commandStarted(let command):
            if entry.run.hasLaunched, command == entry.service.command, states[key]?.isLive != true {
                // Run again by hand in the same terminal.
                entry.run = ServiceRun()
            }
            entry.run.launched()
        case .commandFinished(let code):
            if entry.run.hasLaunched, entry.run.ended(exitCode: code) { failed = code ?? 0 }
        case .directoryChanged, .ready:
            break
        }
        entries[key] = entry
        update(key)
        guard let failed, !isVisible else { return }
        let project = URL(fileURLWithPath: key.project).lastPathComponent
        Notifier.shared.post(.serviceFailure,
                             title: InterfaceLanguage.current.text("\(entry.service.name) stopped with an error") + " · " + project,
                             body: InterfaceLanguage.current.text("The service exited with code \(failed)."),
                             target: .session(session.id))
    }

    /// The session was closed: whatever ran in it is being stopped on purpose.
    func sessionClosed(_ id: TerminalSession.ID) {
        guard let key = entries.first(where: { $0.value.sessionID == id })?.key else { return }
        entries[key]?.run.requestStop()
        entries[key]?.run.ended(exitCode: nil)
        update(key)
    }

    private func followProcesses(of key: Key) {
        guard let entry = entries[key], !entry.shellReports,
              let session = store?.sessions.first(where: { $0.id == entry.sessionID }) else { return }
        if !session.summary.jobs.isEmpty {
            entries[key]?.run.launched()
        } else if entry.run.hasLaunched {
            entries[key]?.run.ended(exitCode: nil)
        }
    }

    private func update(_ key: Key) {
        guard var entry = entries[key] else { return }
        let state = entry.run.state(portAnswers: entry.service.port.map(answeringPorts.contains), at: Date())
        entries[key] = entry
        guard states[key] != state else { return }
        // Its port was open a moment ago and has not been checked since.
        if states[key]?.isLive == true, !state.isLive, let port = entry.service.port { answeringPorts.remove(port) }
        states[key] = state
    }

    private func report(_ error: any Error, project: String) {
        errors[project] = error.localizedDescription
    }
}
