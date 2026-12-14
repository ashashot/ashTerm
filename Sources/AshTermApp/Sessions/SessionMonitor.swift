import AshCore
import Darwin
import Foundation

enum AgentActivity: Sendable, Equatable {
    case working
    case waitingForInput
    /// A status this version does not know; shown as is.
    case other(String)
    case unknown

    init(claudeStatus: String?) {
        switch claudeStatus {
        case "busy", "working", "running": self = .working
        case "idle", "waiting": self = .waitingForInput
        case let status?: self = .other(status)
        case nil: self = .unknown
        }
    }
}

/// An agent's own view of its work: status, tokens, cost.
struct AgentInfo: Sendable, Equatable, Identifiable {
    var id: String { agentSessionID }
    let pid: Int32
    let label: String
    /// The agent's session ID (for Claude Code, what `claude --resume` takes).
    let agentSessionID: String
    let name: String?
    let activity: AgentActivity
    /// Finished its turn and sits at its own prompt, not at a question.
    var isIdle = false
    let model: String?
    let usage: TokenUsage
    /// Price at API rates; `nil` on a subscription or when the model has no known price.
    let costUSD: Double?
    let billing: ClaudeBilling
    let contextTokens: Int
    let contextFraction: Double?
    let requestCount: Int
    /// Latest tool calls, oldest first.
    var actions: [AgentAction] = []
    var toolCounts: [String: Int] = [:]
}

/// What the UI shows about a session, computed off the main thread.
struct SessionSummary: Sendable, Equatable {
    struct Row: Sendable, Equatable, Identifiable {
        var id: Int32 { identity.pid }
        let identity: ProcessIdentity
        let depth: Int
        let name: String
        /// Name with distinguishing arguments, e.g. `python3 -m http.server 8765`.
        let command: String
        let commandLine: String
        let kind: ProcessKind
        let label: String?
        let cpuPercent: Double?
        let footprintBytes: UInt64?
        let ports: [UInt16]
        let workingDirectory: String?
        var agent: AgentInfo?

        var title: String { label ?? command }
    }

    var workingDirectory: String?
    var git: GitStatus?
    var cpuPercent: Double = 0
    var footprintBytes: UInt64 = 0
    var ports: [UInt16] = []
    /// Depth-first order, so a row's descendants follow it with a greater depth.
    var rows: [Row] = []

    var processCount: Int { rows.count }
    var agents: [Row] { rows.filter { $0.kind == .agent } }
    var agentInfos: [AgentInfo] { rows.compactMap(\.agent) }
    /// Everything except the session's own shell.
    var jobs: [Row] { rows.filter { $0.depth > 0 || $0.kind != .shell } }

    /// What the user is running right now: an agent if there is one, else the first non-shell
    /// command under the shell.
    var activity: String? {
        if let agent = agents.first { return agent.title }
        return rows.first { $0.depth > 0 && $0.kind != .shell }?.command
    }

    /// One line for confirmations: "Claude Code, python3 -m http.server :8765 и ещё 3".
    func jobsDescription(limit: Int = 3) -> String {
        let jobs = jobs.sorted { ($0.kind == .agent ? 0 : 1) < ($1.kind == .agent ? 0 : 1) }
        var names = jobs.prefix(limit).map { row in
            let ports = row.ports.filter { !row.title.contains(String($0)) }
            return ports.isEmpty ? row.title : row.title + " " + ports.map { ":\($0)" }.joined(separator: " ")
        }
        if jobs.count > limit { names.append("and \(jobs.count - limit) more") }
        return names.joined(separator: ", ")
    }
}

/// Polls the process table and turns it into per-session summaries.
actor SessionMonitor {
    private var collector = ProcessCollector()
    private var gitCache: [String: (status: GitStatus?, checkedAt: Date)] = [:]
    /// One reader per transcript file, so each tick only reads what was appended.
    private var transcripts: [URL: ClaudeTranscriptReader] = [:]
    /// How each Claude Code process is paid for; fixed for the life of the process.
    private var billings: [Int32: ClaudeBilling] = [:]
    private let gitRefreshInterval: TimeInterval = 3

    /// - Parameter shells: shell PID → session ID. Each shell leads its own Unix session
    ///   (SwiftTerm forks it with `setsid`), so this also catches its `nohup`/`&` jobs.
    func sample(shells: [Int32: String]) -> [String: SessionSummary] {
        let snapshot = collector.snapshot { tree in Self.candidates(in: tree, shells: shells) }
        let tree = ProcessTree(snapshot)

        var result: [String: SessionSummary] = [:]
        for group in SessionResolver.groups(in: tree, knownLeaders: shells.mapValues { .ashterm($0) }) {
            guard case .ashterm(let sid) = group.key, let shellPID = shells.first(where: { $0.value == sid })?.key
            else { continue }
            result[sid] = summarize(group, shell: tree[shellPID])
        }
        return result
    }

    /// Fresh, complete list of a session's processes, for terminating it.
    ///
    /// Unlike `sample`, this also reads the environment of every process reparented to
    /// launchd, to find detached jobs that still carry the session's `ASHTERM_SID`.
    /// Too costly to do every second, fine once per close.
    func members(shell: Int32, sid: String) -> [ProcessIdentity] {
        var collector = ProcessCollector(options: [.arguments])
        let me = getuid()
        let snapshot = collector.snapshot { tree in
            var selected = Self.candidates(in: tree, shells: [shell: sid])
            for process in tree.processes.values where process.ppid == 1 && process.uid == me {
                selected.insert(process.pid)
            }
            return selected
        }
        let tree = ProcessTree(snapshot)
        let group = SessionResolver.groups(in: tree, knownLeaders: [shell: .ashterm(sid)])
            .first { $0.key == .ashterm(sid) }
        return group?.processes.map(\.identity) ?? []
    }

    /// Processes worth inspecting: the shells, their descendants, and anything still in
    /// their Unix sessions after being reparented.
    private static func candidates(in tree: ProcessTree, shells: [Int32: String]) -> Set<Int32> {
        var selected = Set<Int32>()
        for shell in shells.keys {
            selected.insert(shell)
            selected.formUnion(tree.descendants(of: shell).map(\.pid))
        }
        for process in tree.processes.values {
            if let leader = process.sessionLeader, shells[leader] != nil {
                selected.insert(process.pid)
            }
        }
        return selected
    }

    private func summarize(_ group: SessionGroup, shell: ProcessRecord?) -> SessionSummary {
        var depths: [Int32: Int] = [:]
        let rows = group.processes.map { process in
            let depth = depths[process.ppid].map { $0 + 1 } ?? 0
            depths[process.pid] = depth
            let classification = ProcessClassifier.classify(process)
            var row = SessionSummary.Row(
                identity: process.identity,
                depth: depth,
                name: process.displayName,
                command: process.shortCommand,
                commandLine: (process.arguments ?? [process.displayName]).joined(separator: " "),
                kind: classification.kind,
                label: classification.label,
                cpuPercent: process.cpuPercent,
                footprintBytes: process.usage?.footprintBytes,
                ports: Array(Set(process.listeningPorts.map(\.port))).sorted(),
                workingDirectory: process.workingDirectory
            )
            if classification.label == "Claude Code" {
                row.agent = claudeAgent(process)
            }
            return row
        }

        let directory = shell?.workingDirectory
        return SessionSummary(
            workingDirectory: directory,
            git: directory.flatMap(git(at:)),
            cpuPercent: group.cpuPercent,
            footprintBytes: group.footprintBytes,
            ports: Array(Set(group.listeningPorts.map(\.port))).sorted(),
            rows: rows
        )
    }

    private func claudeAgent(_ process: ProcessRecord) -> AgentInfo? {
        let config = ClaudeCode.configDirectory(environment: process.environment)
        guard let info = ClaudeCode.sessionInfo(pid: process.pid, configDirectory: config) else { return nil }

        let billing = billings[process.pid] ?? ClaudeBilling.detect(environment: process.environment, configDirectory: config)
        billings[process.pid] = billing

        var transcript = ClaudeTranscriptSummary()
        if let url = ClaudeCode.transcriptURL(for: info, configDirectory: config) {
            var reader = transcripts[url] ?? ClaudeTranscriptReader(url: url)
            reader.update()
            transcripts[url] = reader
            transcript = reader.summary
        }
        var agent = AgentInfo(
            pid: process.pid,
            label: "Claude Code",
            agentSessionID: info.sessionID,
            name: info.name,
            activity: AgentActivity(claudeStatus: info.status),
            model: transcript.model,
            usage: transcript.usage,
            costUSD: billing == .api ? transcript.costUSD : nil,
            billing: billing,
            contextTokens: transcript.contextTokens,
            contextFraction: transcript.contextFraction,
            requestCount: transcript.requestCount,
            actions: transcript.actions,
            toolCounts: transcript.toolCounts
        )
        agent.isIdle = info.status == "idle"
        return agent
    }

    private func git(at directory: String) -> GitStatus? {
        if let cached = gitCache[directory], Date().timeIntervalSince(cached.checkedAt) < gitRefreshInterval {
            return cached.status
        }
        let status = GitInspector.status(at: directory)
        gitCache[directory] = (status, Date())
        return status
    }
}
