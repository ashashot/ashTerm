/// Parent/child index over a set of processes.
public struct ProcessTree: Sendable {
    public let processes: [Int32: ProcessRecord]
    private let childrenByParent: [Int32: [Int32]]

    public init(_ processes: some Sequence<ProcessRecord>) {
        var byPID: [Int32: ProcessRecord] = [:]
        var children: [Int32: [Int32]] = [:]
        for process in processes {
            byPID[process.pid] = process
        }
        for process in byPID.values where process.ppid != process.pid {
            children[process.ppid, default: []].append(process.pid)
        }
        for key in children.keys {
            children[key]?.sort()
        }
        self.processes = byPID
        self.childrenByParent = children
    }

    public init(_ snapshot: ProcessSnapshot) {
        self.init(snapshot.processes.values)
    }

    public subscript(pid: Int32) -> ProcessRecord? { processes[pid] }

    public func children(of pid: Int32) -> [ProcessRecord] {
        (childrenByParent[pid] ?? []).compactMap { processes[$0] }
    }

    /// All descendants, breadth-first. Does not include `pid` itself.
    ///
    /// The queue is walked by an index instead of `removeFirst()`: removing the first element
    /// of an Array shifts everything after it, which made a deep tree O(n²). Appending and
    /// advancing an index keeps the same breadth-first order in O(n).
    public func descendants(of pid: Int32) -> [ProcessRecord] {
        var result: [ProcessRecord] = []
        var queue = childrenByParent[pid] ?? []
        var seen: Set<Int32> = [pid]
        var head = 0
        while head < queue.count {
            let next = queue[head]
            head += 1
            guard seen.insert(next).inserted, let process = processes[next] else { continue }
            result.append(process)
            queue.append(contentsOf: childrenByParent[next] ?? [])
        }
        return result
    }

    /// Parent, grandparent, … up to the root. Does not include `pid` itself.
    public func ancestors(of pid: Int32) -> [ProcessRecord] {
        var result: [ProcessRecord] = []
        var seen: Set<Int32> = [pid]
        var current = processes[pid]?.ppid
        while let parentPID = current, seen.insert(parentPID).inserted, let parent = processes[parentPID] {
            result.append(parent)
            current = parent.ppid
        }
        return result
    }
}
