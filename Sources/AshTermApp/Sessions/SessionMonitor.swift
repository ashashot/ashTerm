import AshCore
import Foundation

/// What the UI shows about a session, computed off the main thread.
struct SessionSummary: Sendable, Equatable {
    struct Row: Sendable, Equatable, Identifiable {
        var id: Int32 { pid }
        let pid: Int32
        let depth: Int
        let name: String
        let commandLine: String
        let kind: ProcessKind
        let label: String?
        let cpuPercent: Double?
        let footprintBytes: UInt64?
        let ports: [UInt16]
    }

    var workingDirectory: String?
    var git: GitStatus?
    var cpuPercent: Double = 0
    var footprintBytes: UInt64 = 0
    var ports: [UInt16] = []
    var rows: [Row] = []

    var processCount: Int { rows.count }
    var agents: [Row] { rows.filter { $0.kind == .agent } }

    /// What the user is running right now: an agent if there is one, else the first non-shell
    /// command under the shell.
    var activity: String? {
        if let agent = agents.first { return agent.label ?? agent.name }
        return rows.first { $0.depth > 0 && $0.kind != .shell }?.name
    }
}

/// Polls the process table and turns it into per-session summaries.
actor SessionMonitor {
    private var collector = ProcessCollector()
    private var gitCache: [String: (status: GitStatus?, checkedAt: Date)] = [:]
    private let gitRefreshInterval: TimeInterval = 3

    /// - Parameter shells: shell PID → session ID. Each shell leads its own Unix session
    ///   (SwiftTerm forks it with `setsid`), so this also catches its `nohup`/`&` jobs.
    func sample(shells: [Int32: String]) -> [String: SessionSummary] {
        let knownLeaders = shells.mapValues { SessionKey.ashterm($0) }
        let snapshot = collector.snapshot { tree in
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
        let tree = ProcessTree(snapshot)

        var result: [String: SessionSummary] = [:]
        for group in SessionResolver.groups(in: tree, knownLeaders: knownLeaders) {
            guard case .ashterm(let sid) = group.key, let shellPID = shells.first(where: { $0.value == sid })?.key
            else { continue }
            result[sid] = summarize(group, shell: tree[shellPID])
        }
        return result
    }

    private func summarize(_ group: SessionGroup, shell: ProcessRecord?) -> SessionSummary {
        var depths: [Int32: Int] = [:]
        let rows = group.processes.map { process in
            let depth = depths[process.ppid].map { $0 + 1 } ?? 0
            depths[process.pid] = depth
            let classification = ProcessClassifier.classify(process)
            return SessionSummary.Row(
                pid: process.pid,
                depth: depth,
                name: process.displayName,
                commandLine: (process.arguments ?? [process.displayName]).joined(separator: " "),
                kind: classification.kind,
                label: classification.label,
                cpuPercent: process.cpuPercent,
                footprintBytes: process.usage?.footprintBytes,
                ports: Array(Set(process.listeningPorts.map(\.port))).sorted()
            )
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

    private func git(at directory: String) -> GitStatus? {
        if let cached = gitCache[directory], Date().timeIntervalSince(cached.checkedAt) < gitRefreshInterval {
            return cached.status
        }
        let status = GitInspector.status(at: directory)
        gitCache[directory] = (status, Date())
        return status
    }
}
