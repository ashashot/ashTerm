import Darwin
import Foundation

public enum ProcessSignaler {
    /// Whether the process still exists and is the same one (not a reused PID).
    public static func isAlive(_ process: ProcessIdentity) -> Bool {
        guard let info = Kernel.process(pid: process.pid) else { return false }
        // Zombies are dead for our purposes: they hold no resources, only an exit status.
        guard info.kp_proc.p_stat != SZOMB else { return false }
        return Kernel.record(from: info).startTime == process.startTime
    }

    /// Sends `signal` only if the PID still refers to the same process.
    @discardableResult
    public static func send(_ signal: Int32, to process: ProcessIdentity) -> Bool {
        guard isAlive(process) else { return false }
        return kill(process.pid, signal) == 0
    }

    /// Asks processes to quit, then forces the ones that did not.
    ///
    /// Sends `signal` (SIGTERM by default) to every process, waits up to `gracePeriod`
    /// for them to exit, then sends SIGKILL to the rest.
    /// - Returns: processes still alive afterwards — normally ones we may not signal,
    ///   such as programs started with `sudo`.
    public static func terminate(
        _ processes: [ProcessIdentity],
        signal: Int32 = SIGTERM,
        gracePeriod: Duration = .seconds(3)
    ) async -> [ProcessIdentity] {
        var remaining = processes.filter { send(signal, to: $0) || isAlive($0) }
        let clock = ContinuousClock()
        let deadline = clock.now + gracePeriod
        while !remaining.isEmpty, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            remaining = remaining.filter(isAlive)
        }
        for process in remaining {
            send(SIGKILL, to: process)
        }
        if !remaining.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return remaining.filter(isAlive)
    }
}
