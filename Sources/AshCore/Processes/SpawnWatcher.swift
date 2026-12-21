import Darwin
import Foundation
import Synchronization

/// A process seen being started, possibly too short-lived for the once-a-second snapshot.
public struct SpawnedProcess: Sendable, Equatable, Identifiable {
    public var id: ProcessIdentity { identity }
    public let identity: ProcessIdentity
    public let parent: Int32
    /// The watched process it descends from; callers map this to their session.
    public let root: Int32
    public var name: String
    public var command: String
    public var exitedAt: Date?

    public var duration: TimeInterval? { exitedAt.map { $0.timeIntervalSince(identity.startTime) } }
}

/// Follows process trees with kqueue (`EVFILT_PROC`): each `fork` in a watched process makes
/// its new children watched too, `exec` refreshes their command line, `exit` stamps the end.
///
/// This catches commands that live for milliseconds, such as a `python3 -c …` an agent runs.
/// A grandchild that forks and exits before its parent's registration lands can still be
/// missed; that window is microseconds.
public final class SpawnWatcher: @unchecked Sendable {
    private let queue: Int32
    private let state = Mutex(State())
    private let onEvent: @Sendable (SpawnedProcess) -> Void
    /// The `KERN_PROCARGS2` buffer, reused across records: it holds about 1 MB, and allocating
    /// one per fork or exec made a burst of short-lived processes pay for it every time.
    private let argumentsBuffer = Mutex<[UInt8]>([])

    private struct State {
        /// Watched PID → the root it descends from.
        var roots: [Int32: Int32] = [:]
        var known: [Int32: SpawnedProcess] = [:]
        var stopped = false
    }

    /// - Parameter onEvent: called on a background thread whenever a process starts, execs or exits.
    public init(onEvent: @escaping @Sendable (SpawnedProcess) -> Void) {
        queue = kqueue()
        self.onEvent = onEvent
        let thread = Thread { [self] in run() }
        thread.name = "ashTerm spawn watcher"
        thread.start()
    }

    deinit {
        close(queue)
    }

    public func stop() {
        state.withLock { $0.stopped = true }
    }

    /// Starts following `pid` and everything it starts later. Idempotent.
    public func watch(_ pid: Int32) {
        register(pid, root: pid, notify: false)
    }

    /// Stops following processes that descend from `root`.
    public func forget(root: Int32) {
        state.withLock { state in
            state.roots = state.roots.filter { $0.value != root }
            state.known = state.known.filter { $0.value.root != root }
        }
    }

    private func register(_ pid: Int32, root: Int32, notify: Bool) {
        let isNew = state.withLock { state in
            guard state.roots[pid] == nil else { return false }
            state.roots[pid] = root
            return true
        }
        guard isNew else { return }
        var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_CLEAR),
                            fflags: Self.watchedEvents, data: 0, udata: nil)
        guard kevent(queue, &change, 1, nil, 0, nil) == 0 else {
            // Already gone; it still counts as seen if it was new.
            state.withLock { _ = $0.roots.removeValue(forKey: pid) }
            return
        }
        if notify { record(pid, root: root) }
        // Children forked before the registration landed.
        for child in Self.children(of: pid) {
            register(child, root: root, notify: true)
        }
    }

    private func run() {
        // `kevent` is both a struct and a function; the labelled initializer picks the struct.
        var events = Array(repeating: kevent(ident: 0, filter: 0, flags: 0, fflags: 0, data: 0, udata: nil), count: 32)
        var timeout = timespec(tv_sec: 1, tv_nsec: 0)
        while !state.withLock({ $0.stopped }) {
            let count = kevent(queue, nil, 0, &events, Int32(events.count), &timeout)
            guard count > 0 else { continue }
            for event in events.prefix(Int(count)) {
                let pid = Int32(event.ident)
                guard let root = state.withLock({ $0.roots[pid] }) else { continue }
                let flags = event.fflags
                if flags & Self.fork != 0 {
                    for child in Self.children(of: pid) {
                        register(child, root: root, notify: true)
                    }
                }
                if flags & Self.exec != 0 {
                    record(pid, root: root)
                }
                if flags & Self.exit != 0 {
                    let ended = state.withLock { state -> SpawnedProcess? in
                        state.roots[pid] = nil
                        guard var process = state.known.removeValue(forKey: pid) else { return nil }
                        process.exitedAt = Date()
                        return process
                    }
                    if let ended { onEvent(ended) }
                }
            }
        }
    }

    /// Reads name and arguments now, while the process still exists.
    private func record(_ pid: Int32, root: Int32) {
        guard let info = Kernel.process(pid: pid) else { return }
        let base = Kernel.record(from: info)
        let arguments = argumentsBuffer.withLock { buffer -> [String] in
            Kernel.argumentsAndEnvironment(pid: pid, buffer: &buffer)?.arguments ?? []
        }
        var process = SpawnedProcess(
            identity: base.identity, parent: base.ppid, root: root,
            name: arguments.first.map { ($0 as NSString).lastPathComponent } ?? base.name,
            command: arguments.isEmpty ? base.name : arguments.joined(separator: " ")
        )
        let changed = state.withLock { state -> Bool in
            let previous = state.known[pid]
            if previous?.identity.startTime == process.identity.startTime, previous?.command == process.command { return false }
            if let previous, previous.identity == process.identity { process.exitedAt = previous.exitedAt }
            state.known[pid] = process
            return true
        }
        if changed { onEvent(process) }
    }

    private static let fork = UInt32(truncatingIfNeeded: NOTE_FORK)
    private static let exec = UInt32(truncatingIfNeeded: NOTE_EXEC)
    private static let exit = UInt32(truncatingIfNeeded: NOTE_EXIT)
    private static let watchedEvents = fork | exec | exit

    static func children(of pid: Int32) -> [Int32] {
        var pids = [Int32](repeating: 0, count: 256)
        let count = pids.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count))).filter { $0 > 0 }
    }
}
