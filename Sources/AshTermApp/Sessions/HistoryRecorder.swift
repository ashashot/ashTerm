import AshCore
import Foundation

/// Writes what happens in sessions to the history database.
///
/// Live data arrives every second; peaks are accumulated in memory and flushed every few
/// seconds, so the database sees a handful of small transactions instead of a constant stream.
@MainActor
final class HistoryRecorder {
    let store: HistoryStore?
    private let flushInterval: TimeInterval = 5
    private var lastFlush: [String: Date] = [:]
    private var processes: [String: [ProcessIdentity: HistoryProcess]] = [:]
    private var agentsFirstSeen: [String: Date] = [:]
    private var gitBranches: [String: String] = [:]
    /// Writes run one after another, in the order they were requested.
    private var lastWrite: Task<Void, Never>?

    nonisolated static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ashTerm")
    }

    nonisolated static var outputDirectory: URL { supportDirectory.appendingPathComponent("output") }

    init() {
        do {
            store = try HistoryStore(url: Self.supportDirectory.appendingPathComponent("history.sqlite"))
        } catch {
            NSLog("ashTerm: history disabled, cannot open database: %@", String(describing: error))
            store = nil
        }
    }

    /// Ends sessions a crash left open and applies the retention setting.
    /// - Parameter openIDs: sessions of this launch, which must stay open.
    func prepare(openIDs: Set<String>) async {
        guard let store else { return }
        await drain()
        try? await store.closeDanglingSessions(except: openIDs)
        for session in (try? await store.sessions(endedOnly: true)) ?? [] {
            if (try? await store.deleteSessionIfEmpty(id: session.id)) == true, let path = session.outputPath {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
        let days = UserDefaults.standard.integer(forKey: Preferences.historyRetentionDays)
        guard days > 0, let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else { return }
        for path in (try? await store.deleteSessions(endedBefore: cutoff)) ?? [] {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private func enqueue(_ write: @escaping @Sendable (HistoryStore) async throws -> Void) {
        guard let store else { return }
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            try? await write(store)
        }
    }

    /// Waits until everything queued so far is written.
    func drain() async {
        await lastWrite?.value
    }

    func sessionStarted(_ session: TerminalSession) {
        let record = HistorySession(id: session.id, name: session.displayName, directory: session.workingDirectory,
                                    startedAt: session.startedAt)
        enqueue { try await $0.startSession(record) }
    }

    func record(_ session: TerminalSession) {
        let summary = session.summary
        let now = Date()

        var peaks = processes[session.id] ?? [:]
        for row in summary.rows {
            var process = peaks[row.identity] ?? HistoryProcess(
                sessionID: session.id, identity: row.identity, name: row.name, command: row.commandLine,
                kind: row.kind.rawValue, firstSeen: now, lastSeen: now, cpuPeak: 0, memoryPeak: 0, ports: []
            )
            process.lastSeen = now
            process.cpuPeak = max(process.cpuPeak, row.cpuPercent ?? 0)
            process.memoryPeak = max(process.memoryPeak, row.footprintBytes ?? 0)
            if !row.ports.isEmpty { process.ports = row.ports }
            peaks[row.identity] = process
        }
        processes[session.id] = peaks

        for agent in summary.agentInfos {
            for action in agent.actions where action.finishedAt != nil && !recordedActions.contains(action.id) {
                recordedActions.insert(action.id)
                let failed = action.failed == true ? " (error)" : ""
                addEvent(session, kind: "agent-tool", detail: "\(action.tool): \(action.summary)\(failed)", at: action.startedAt)
            }
        }

        if let branch = summary.git?.branch, gitBranches[session.id] != branch {
            if gitBranches[session.id] != nil {
                addEvent(session, kind: "git-branch", detail: branch)
            }
            gitBranches[session.id] = branch
        }

        if now.timeIntervalSince(lastFlush[session.id] ?? .distantPast) >= flushInterval {
            flush(session, at: now)
        }
    }

    /// A process the snapshot may never have seen; it still belongs in the session's history.
    func recordExited(_ process: SpawnedProcess, in session: TerminalSession) {
        guard let end = process.exitedAt, processes[session.id]?[process.identity] == nil else { return }
        let record = HistoryProcess(
            sessionID: session.id, identity: process.identity, name: process.name, command: process.command,
            kind: ProcessClassifier.classify(ProcessRecord(pid: process.identity.pid, ppid: process.parent,
                                                           name: process.name, arguments: process.command.components(separatedBy: " "))).kind.rawValue,
            firstSeen: process.identity.startTime, lastSeen: end, cpuPeak: 0, memoryPeak: 0, ports: []
        )
        enqueue { try await $0.saveProcesses([record]) }
    }

    func handle(_ event: ShellEvent, in session: TerminalSession) {
        if case .commandStarted = event { usedSessions.insert(session.id) }
        guard UserDefaults.standard.bool(forKey: Preferences.recordCommands) else { return }
        let now = Date()
        switch event {
        case .commandStarted(let command):
            let directory = session.workingDirectory
            let id = session.id
            enqueue { try await $0.startCommand(sessionID: id, command: command, directory: directory, at: now) }
        case .commandFinished(let code):
            let id = session.id
            enqueue { try await $0.finishCommand(sessionID: id, exitCode: code, at: now) }
        case .directoryChanged, .ready:
            break
        }
    }

    /// Sessions where a command ran, even if command recording is off.
    private var usedSessions: Set<String> = []

    /// Agent tool calls already written, so each lands in the timeline once.
    private var recordedActions: Set<String> = []

    /// What a room agent's session is about, recorded when it is launched.
    struct RoomContext {
        var agentID: String
        var roleID: String
        var taskID: String?
        var parentTaskID: String?
        /// `true` when the agent had several tasks in progress, so the task binding is a guess.
        var taskBindingEstimated: Bool?
        /// Rough size of the launch instructions in tokens; an estimate, never a provider figure.
        var instructionsTokens: Int
    }

    private var roomContexts: [String: RoomContext] = [:]

    /// Remembers what the session's room agent works on, for the history record. Once the
    /// agent has worked on more than one task in a session, the binding is a guess: the token
    /// counters cover the whole session and cannot be split back onto a single task.
    func setRoomContext(_ context: RoomContext, for sessionID: String) {
        var context = context
        if let old = roomContexts[sessionID],
           old.taskBindingEstimated == true || (old.taskID != nil && old.taskID != context.taskID) {
            context.taskBindingEstimated = true
        }
        roomContexts[sessionID] = context
    }

    /// Re-reads the task the agent works on while its session runs, so the history binding
    /// follows the work; the instructions size stays as recorded at launch.
    func refreshRoomContext(agent: RoomAgent, project: String) {
        guard let sessionID = agent.sessionID, var context = roomContexts[sessionID] else { return }
        let active = Self.activeTasks(of: agent, in: project)
        let task = active.first
        if context.taskID != nil && context.taskID != task?.id { context.taskBindingEstimated = true }
        if context.taskBindingEstimated != true {
            context.taskBindingEstimated = task == nil ? nil : (active.count > 1)
        }
        context.taskID = task?.id
        context.parentTaskID = task?.parentID
        roomContexts[sessionID] = context
    }

    /// The tasks in progress for the agent, most recently updated first.
    private static func activeTasks(of agent: RoomAgent, in project: String) -> [ProjectTask] {
        let tasks = (try? ProjectTaskStore.load(project: project)) ?? []
        return tasks.filter { $0.agentID == agent.id && $0.status == .inProgress }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Builds the context of a room agent's launch: its task when one is in progress (the most
    /// recently updated when several, marked as an estimate), the task's parent task, and a
    /// four-characters-per-token estimate of the instructions.
    static func roomContext(agent: RoomAgent, project: String, instructions: String) -> RoomContext {
        let active = activeTasks(of: agent, in: project)
        let task = active.max(by: { $0.updatedAt < $1.updatedAt })
        return RoomContext(agentID: agent.id, roleID: agent.roleID, taskID: task?.id,
                           parentTaskID: task?.parentID,
                           taskBindingEstimated: task == nil ? nil : active.count > 1,
                           instructionsTokens: LaunchContextBuilder.estimateTokens(instructions))
    }

    func addEvent(_ session: TerminalSession, kind: String, detail: String?, at date: Date = Date()) {
        let event = HistoryEvent(sessionID: session.id, at: date, kind: kind, detail: detail)
        enqueue { try await $0.addEvent(event) }
    }

    /// Final write when a session closes: totals, output snapshot, end time.
    /// - Returns: where the output snapshot was saved, if it was.
    @discardableResult
    func sessionEnded(_ session: TerminalSession) async -> String? {
        let now = Date()
        flush(session, at: now)
        let outputPath = saveOutput(of: session)
        let id = session.id
        enqueue { try await $0.endSession(id: id, at: now, outputPath: outputPath) }
        await drain()
        // A session where nothing happened is not worth keeping in the history.
        if !usedSessions.contains(id), (try? await store?.deleteSessionIfEmpty(id: id)) == true {
            if let outputPath { try? FileManager.default.removeItem(atPath: outputPath) }
            processes[id] = nil
            lastFlush[id] = nil
            gitBranches[id] = nil
            roomContexts[id] = nil
            return nil
        }
        usedSessions.remove(id)
        processes[session.id] = nil
        lastFlush[session.id] = nil
        gitBranches[session.id] = nil
        roomContexts[session.id] = nil
        return outputPath
    }

    private func flush(_ session: TerminalSession, at now: Date) {
        lastFlush[session.id] = now
        let summary = session.summary
        let name = session.displayName
        let directory = summary.workingDirectory ?? session.workingDirectory
        let branch = summary.git?.branch
        let processList = Array((processes[session.id] ?? [:]).values)
        let agents = session.agentHistory.values.map { agent in
            let key = session.id + "/" + agent.agentSessionID
            let firstSeen = agentsFirstSeen[key] ?? now
            agentsFirstSeen[key] = firstSeen
            let context = roomContexts[session.id]
            return HistoryAgent(
                sessionID: session.id, agentSessionID: agent.agentSessionID, label: agent.label, name: agent.name,
                model: agent.model, firstSeen: firstSeen, lastSeen: now, usage: agent.usage,
                costUSD: agent.billing == .api ? agent.costUSD : nil, requests: agent.requestCount,
                billing: agent.billing,
                roomAgentID: context?.agentID, roleID: context?.roleID, taskID: context?.taskID,
                parentTaskID: context?.parentTaskID, taskBindingEstimated: context?.taskBindingEstimated,
                instructionsTokens: context?.instructionsTokens
            )
        }
        let cpu = session.history.map(\.cpuPercent).max() ?? summary.cpuPercent
        let memory = session.history.map(\.footprintBytes).max() ?? summary.footprintBytes
        let processCount = summary.processCount
        let id = session.id
        enqueue { store in
            try await store.updateSession(id: id, name: name, directory: directory, gitBranch: branch,
                                          cpu: cpu, memory: memory, processes: processCount)
            try await store.saveProcesses(processList)
            for agent in agents { try await store.saveAgent(agent) }
        }
    }

    /// Plain-text copy of the scrollback, trimmed to the configured size from the top.
    private func saveOutput(of session: TerminalSession) -> String? {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Preferences.saveOutput) else { return nil }
        var data = session.terminalView.getTerminal().getBufferAsData(kind: .normal)
        // Drop the blank screen rows below the last output.
        while data.last == UInt8(ascii: "\n"), data.dropLast().last == UInt8(ascii: "\n") { data.removeLast() }
        let limit = max(defaults.integer(forKey: Preferences.outputLimitMB), 1) * 1_048_576
        if data.count > limit {
            data = data.suffix(limit)
            if let newline = data.firstIndex(of: UInt8(ascii: "\n")) { data = data[(newline + 1)...] }
        }
        guard !data.isEmpty else { return nil }
        let url = Self.outputDirectory.appendingPathComponent(session.id + ".txt")
        do {
            try FileManager.default.createDirectory(at: Self.outputDirectory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url.path
        } catch {
            return nil
        }
    }
}
