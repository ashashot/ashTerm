/// Identifies the terminal session a process belongs to.
public enum SessionKey: Hashable, Sendable, Comparable, CustomStringConvertible {
    /// A session started by ashTerm, tagged through the `ASHTERM_SID` environment variable.
    case ashterm(String)
    /// Any other terminal session (Terminal.app, iTerm2, …), identified by its tty.
    case tty(String)

    public var description: String {
        switch self {
        case .ashterm(let sid): "sid:\(sid)"
        case .tty(let name): name
        }
    }
}

public struct SessionGroup: Sendable, Identifiable {
    public var id: SessionKey { key }

    public let key: SessionKey
    /// All processes of the session, ordered as a depth-first walk from the roots.
    public let processes: [ProcessRecord]
    /// Processes whose parent is outside the session (normally `login` or the shell).
    public let roots: [ProcessRecord]

    public var cpuPercent: Double { processes.reduce(0) { $0 + ($1.cpuPercent ?? 0) } }
    public var footprintBytes: UInt64 { processes.reduce(0) { $0 + ($1.usage?.footprintBytes ?? 0) } }
    public var listeningPorts: [ListeningPort] { Array(Set(processes.flatMap(\.listeningPorts))).sorted() }

    /// The outermost shell — its working directory is where the user is.
    public var shell: ProcessRecord? {
        processes.first { ProcessClassifier.classify($0).kind == .shell }
    }
}

public enum SessionResolver {
    public static let environmentKey = "ASHTERM_SID"

    /// Groups processes into sessions.
    ///
    /// A process belongs to a session by, in order:
    /// 1. its own `ASHTERM_SID` (readable only for non-Apple binaries);
    /// 2. its Unix session leader, if `knownLeaders` maps it. The app passes its shells here:
    ///    it identifies the shell itself (whose environment macOS hides) and keeps
    ///    `nohup`/`&` processes after their tab closed and the tty was revoked;
    /// 3. its own tty;
    /// 4. the session of its nearest ancestor — keeps children that called `setsid`
    ///    attached while their parent is alive.
    ///
    /// A process that called `setsid`, got reparented to launchd and has no readable
    /// `ASHTERM_SID` cannot be attributed from a single snapshot.
    public static func groups(in tree: ProcessTree, knownLeaders: [Int32: SessionKey] = [:]) -> [SessionGroup] {
        var cache: [Int32: SessionKey?] = [:]
        var members: [SessionKey: Set<Int32>] = [:]
        for pid in tree.processes.keys {
            if let key = key(for: pid, in: tree, knownLeaders: knownLeaders, cache: &cache) {
                members[key, default: []].insert(pid)
            }
        }

        return members.map { key, pids in
            let roots = pids.compactMap { tree[$0] }
                .filter { !pids.contains($0.ppid) }
                .sorted { $0.pid < $1.pid }
            var ordered: [ProcessRecord] = []
            func walk(_ process: ProcessRecord) {
                ordered.append(process)
                for child in tree.children(of: process.pid) where pids.contains(child.pid) {
                    walk(child)
                }
            }
            roots.forEach(walk)
            return SessionGroup(key: key, processes: ordered, roots: roots)
        }
        .sorted { $0.key < $1.key }
    }

    public static func key(for pid: Int32, in tree: ProcessTree, knownLeaders: [Int32: SessionKey] = [:]) -> SessionKey? {
        var cache: [Int32: SessionKey?] = [:]
        return key(for: pid, in: tree, knownLeaders: knownLeaders, cache: &cache)
    }

    private static func key(
        for pid: Int32, in tree: ProcessTree, knownLeaders: [Int32: SessionKey], cache: inout [Int32: SessionKey?]
    ) -> SessionKey? {
        // Walk up until something decides the key, then memoize the whole chain.
        var chain: [Int32] = []
        var current: Int32? = pid
        var resolved: SessionKey?
        while let pid = current, pid > 1, let process = tree[pid] {
            if let cached = cache[pid] {
                resolved = cached
                break
            }
            chain.append(pid)
            if let sid = process.environment?[environmentKey], !sid.isEmpty {
                resolved = .ashterm(sid)
                break
            }
            if let leader = process.sessionLeader, let known = knownLeaders[leader] {
                resolved = known
                break
            }
            if let tty = process.tty {
                resolved = .tty(tty)
                break
            }
            current = process.ppid == pid ? nil : process.ppid
        }
        for pid in chain {
            cache[pid] = resolved
        }
        return resolved
    }
}
