import Darwin
import Foundation

public struct CollectOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// CPU time, memory, threads.
    public static let usage = CollectOptions(rawValue: 1 << 0)
    /// Executable path and working directory.
    public static let paths = CollectOptions(rawValue: 1 << 1)
    /// Command-line arguments and environment (needed for `ASHTERM_SID`).
    public static let arguments = CollectOptions(rawValue: 1 << 2)
    /// TCP ports in LISTEN state.
    public static let ports = CollectOptions(rawValue: 1 << 3)

    public static let all: CollectOptions = [.usage, .paths, .arguments, .ports]
}

public struct ProcessSnapshot: Sendable {
    public let takenAt: Date
    public let processes: [Int32: ProcessRecord]
}

/// Takes process snapshots and derives CPU % from the difference with the previous one.
///
/// Not thread-safe: own one collector per polling loop.
public struct ProcessCollector {
    public var options: CollectOptions
    /// Decides which processes get detail fields. Defaults to the current user's processes,
    /// since libproc refuses to inspect others without root anyway.
    public var shouldInspect: @Sendable (ProcessRecord) -> Bool

    private var previousCPU: [ProcessKey: UInt64] = [:]
    private var previousUptime: UInt64?
    private var argumentsBuffer: [UInt8] = []
    /// Listening ports per process instance, reused for a few seconds. The port scan is the
    /// costliest part of a tick — `PROC_PIDLISTFDS` plus one `proc_pidfdinfo` per socket file
    /// descriptor — and a process's listeners barely change moment to moment. Keyed by pid and
    /// start time so a reused pid never inherits the old process's ports. Only the monitoring
    /// path uses this; termination reads ports through a fresh, separate collector.
    private var portCache: [ProcessKey: (ports: [ListeningPort], at: Date)] = [:]

    /// How long a process's ports are trusted before they are read again.
    public var portCacheTTL: TimeInterval = 5

    public init(
        options: CollectOptions = .all,
        shouldInspect: @escaping @Sendable (ProcessRecord) -> Bool = { $0.uid == getuid() }
    ) {
        self.options = options
        self.shouldInspect = shouldInspect
    }

    /// Snapshot with details for every process accepted by `shouldInspect`.
    public mutating func snapshot() -> ProcessSnapshot {
        let filter = shouldInspect
        return snapshot { tree in Set(tree.processes.values.filter(filter).map(\.pid)) }
    }

    /// Snapshot with details only for the PIDs chosen by `select`, which sees the cheap
    /// process table first. Reading details is the expensive part, so a monitor that only
    /// cares about a few sessions should not pay for all ~1000 processes on the machine.
    public mutating func snapshot(inspecting select: (ProcessTree) -> Set<Int32>) -> ProcessSnapshot {
        let uptime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let elapsed = previousUptime.map { Double(uptime - $0) }
        var currentCPU: [ProcessKey: UInt64] = [:]
        var processes: [Int32: ProcessRecord] = [:]

        for info in Kernel.allProcesses() {
            let record = Kernel.record(from: info)
            if record.pid > 0 { processes[record.pid] = record }
        }
        let selected = select(ProcessTree(processes.values))

        for pid in selected {
            guard var record = processes[pid] else { continue }
            if options.contains(.usage), let usage = Kernel.usage(pid: record.pid) {
                record.usage = usage
                let key = ProcessKey(record)
                currentCPU[key] = usage.cpuTimeNanoseconds
                if let elapsed, elapsed > 0, let before = previousCPU[key] {
                    let delta = usage.cpuTimeNanoseconds >= before ? usage.cpuTimeNanoseconds - before : 0
                    record.cpuPercent = Double(delta) / elapsed * 100
                }
            }
            if options.contains(.paths) {
                record.executablePath = Kernel.executablePath(pid: record.pid)
                record.workingDirectory = Kernel.workingDirectory(pid: record.pid)
            }
            if options.contains(.arguments), let decoded = Kernel.argumentsAndEnvironment(pid: record.pid, buffer: &argumentsBuffer) {
                record.arguments = decoded.arguments
                record.environment = decoded.environment
            }
            if options.contains(.ports) {
                let key = ProcessKey(record)
                if let cached = portCache[key], Date().timeIntervalSince(cached.at) < portCacheTTL {
                    record.listeningPorts = cached.ports
                } else {
                    let ports = Kernel.listeningPorts(pid: record.pid)
                    portCache[key] = (ports, Date())
                    record.listeningPorts = ports
                }
            }
            processes[pid] = record
        }

        // Forget the ports of processes that are gone, so the cache stays bounded.
        if !portCache.isEmpty {
            let alive = Set(processes.keys)
            portCache = portCache.filter { alive.contains($0.key.pid) }
        }

        previousCPU = currentCPU
        previousUptime = uptime
        return ProcessSnapshot(takenAt: Date(), processes: processes)
    }
}

/// PIDs get reused; pairing with start time keeps CPU deltas from mixing two processes.
private struct ProcessKey: Hashable {
    let pid: Int32
    let start: Date
    init(_ record: ProcessRecord) {
        pid = record.pid
        start = record.startTime
    }
}
