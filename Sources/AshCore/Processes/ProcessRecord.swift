import Foundation

/// One process as seen at the moment of a snapshot.
///
/// Identity fields come from the kernel process table and are available for every process.
/// Detail fields (`usage`, paths, arguments, environment, ports) are only filled for processes
/// we are allowed to inspect — in practice, processes owned by the current user.
public struct ProcessRecord: Sendable, Hashable, Identifiable {
    public var id: Int32 { pid }

    public let pid: Int32
    public let ppid: Int32
    public let pgid: Int32
    public let uid: UInt32
    /// Short kernel name (`p_comm`, max 16 chars). Prefer `displayName`.
    public let name: String
    /// Controlling terminal, e.g. `ttys009`. `nil` for processes without one.
    public let tty: String?
    /// PID of the Unix session leader (`getsid`), normally the shell of the terminal tab.
    /// Survives `&`, `nohup`, `disown` and the leader's death; only `setsid` changes it.
    public let sessionLeader: Int32?
    public let startTime: Date

    public var usage: ResourceUsage?
    /// CPU usage since the previous snapshot, in percent of one core (can exceed 100).
    public var cpuPercent: Double?
    public var executablePath: String?
    public var workingDirectory: String?
    public var arguments: [String]?
    /// `nil` when unreadable. macOS hides the environment of Apple platform binaries
    /// (`zsh`, `login`, `sleep`, …) even from the same user; third-party ones are readable.
    public var environment: [String: String]?
    public var listeningPorts: [ListeningPort]

    public init(
        pid: Int32,
        ppid: Int32,
        pgid: Int32 = 0,
        uid: UInt32 = 0,
        name: String,
        tty: String? = nil,
        sessionLeader: Int32? = nil,
        startTime: Date = .distantPast,
        usage: ResourceUsage? = nil,
        cpuPercent: Double? = nil,
        executablePath: String? = nil,
        workingDirectory: String? = nil,
        arguments: [String]? = nil,
        environment: [String: String]? = nil,
        listeningPorts: [ListeningPort] = []
    ) {
        self.pid = pid
        self.ppid = ppid
        self.pgid = pgid
        self.uid = uid
        self.name = name
        self.tty = tty
        self.sessionLeader = sessionLeader
        self.startTime = startTime
        self.usage = usage
        self.cpuPercent = cpuPercent
        self.executablePath = executablePath
        self.workingDirectory = workingDirectory
        self.arguments = arguments
        self.environment = environment
        self.listeningPorts = listeningPorts
    }

    public var identity: ProcessIdentity { ProcessIdentity(pid: pid, startTime: startTime) }

    /// Name plus the arguments that tell runs of the same program apart, for display:
    /// `python3 -m http.server 8765` rather than `Python`. Paths are shortened to file names.
    public var shortCommand: String {
        guard let arguments, arguments.count > 1 else { return displayName }
        let rest = arguments.dropFirst().prefix(4).map { argument in
            argument.hasPrefix("/") ? String(argument.split(separator: "/").last ?? Substring(argument)) : argument
        }
        let suffix = arguments.count > 5 ? " …" : ""
        return ([displayName] + rest).joined(separator: " ") + suffix
    }

    /// The name the process was started as (`argv[0]`), like `ps` shows it. Falls back to the
    /// executable file name, then to the kernel name (truncated to 16 chars).
    ///
    /// `argv[0]` matters for versioned installs: Claude Code runs from
    /// `~/.local/share/claude/versions/2.1.296` but is started as `claude`.
    public var displayName: String {
        if let first = arguments?.first, let last = first.split(separator: "/").last {
            return String(last)
        }
        if let executablePath, let last = executablePath.split(separator: "/").last {
            return String(last)
        }
        return name
    }
}

public struct ResourceUsage: Sendable, Hashable {
    /// Total user + system CPU time consumed since process start.
    public let cpuTimeNanoseconds: UInt64
    public let residentBytes: UInt64
    /// Physical footprint — the number Activity Monitor shows as "Memory".
    public let footprintBytes: UInt64
    public let threadCount: Int32

    public init(cpuTimeNanoseconds: UInt64, residentBytes: UInt64, footprintBytes: UInt64, threadCount: Int32) {
        self.cpuTimeNanoseconds = cpuTimeNanoseconds
        self.residentBytes = residentBytes
        self.footprintBytes = footprintBytes
        self.threadCount = threadCount
    }
}

public struct ListeningPort: Sendable, Hashable, Comparable {
    public enum Family: Sendable, Hashable { case ipv4, ipv6 }

    public let port: UInt16
    public let family: Family

    public init(port: UInt16, family: Family) {
        self.port = port
        self.family = family
    }

    public static func < (lhs: ListeningPort, rhs: ListeningPort) -> Bool {
        (lhs.port, lhs.family == .ipv4 ? 0 : 1) < (rhs.port, rhs.family == .ipv4 ? 0 : 1)
    }
}

/// A PID paired with its start time. PIDs are reused, so signals and bookkeeping go through
/// this pair to never hit an unrelated process that happens to get the same number later.
public struct ProcessIdentity: Sendable, Hashable {
    public let pid: Int32
    public let startTime: Date

    public init(pid: Int32, startTime: Date) {
        self.pid = pid
        self.startTime = startTime
    }
}
