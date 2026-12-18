import Foundation

/// Reconcile work with the current roster before typing a notice into an idle session.
/// A reassignment or completion cancels any notice still waiting for the previous agent.
public struct ProjectTaskDelivery {
    private struct Route: Equatable {
        let agentID: String
        let sessionID: String?
        let revisionCount: Int
        let distributing: Bool
        let roomID: String?
    }

    private var routes: [String: Route] = [:]
    private var pending: Set<String> = []
    /// Parents whose subtasks are all done, and subtasks that are blocked, by parent.
    private var settled: Set<String> = []
    private var blocked: [String: String] = [:]
    private var pendingSettled: Set<String> = []
    private var pendingBlocked: Set<String> = []

    public init() {}

    public mutating func update(_ tasks: [ProjectTask], roster: Roster) {
        var next: [String: Route] = [:]
        for task in tasks {
            // Not announced until it can start.
            guard ProjectTaskStore.unfinishedDependencies(of: task, in: tasks).isEmpty else { continue }
            let task = task.normalized(in: roster)
            // Only generated IDs may enter terminal input. Titles and descriptions stay in the CLI.
            guard task.id.utf8.count == 8, task.id.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  let agent = ProjectTaskStore.recipient(for: task, roster: roster) else { continue }
            let route = Route(agentID: agent.id, sessionID: agent.sessionID,
                              revisionCount: task.revisions?.count ?? 0, distributing: task.agentID == nil, roomID: task.roomID)
            next[task.id] = route
            if routes[task.id] != route { pending.insert(task.id) }
        }
        pending.formIntersection(next.keys)
        routes = next
        updateParents(tasks)
    }

    /// Whoever runs a parent task is told when its subtasks are all done or one is blocked.
    private mutating func updateParents(_ tasks: [ProjectTask]) {
        let children = Dictionary(grouping: tasks.filter { $0.parentID != nil }, by: { $0.parentID ?? "" })
            .filter { routes[$0.key] != nil }
        let nowSettled = Set(children.filter { $0.value.allSatisfy { $0.status == .done } }.keys)
        let nowBlocked = children.reduce(into: [String: String]()) { result, entry in
            for child in entry.value where child.status == .blocked && child.id.utf8.count == 8
                && child.id.allSatisfy({ $0.isASCII && $0.isHexDigit }) { result[child.id] = entry.key }
        }
        pendingSettled = pendingSettled.union(nowSettled.subtracting(settled)).intersection(nowSettled)
        pendingBlocked = pendingBlocked.union(Set(nowBlocked.keys).subtracting(blocked.keys)).intersection(nowBlocked.keys)
        settled = nowSettled
        blocked = nowBlocked
    }

    public func hasPending(for agent: RoomAgent) -> Bool {
        pending.union(pendingSettled).union(pendingBlocked.compactMap { blocked[$0] })
            .contains { routes[$0]?.agentID == agent.id }
    }

    public mutating func takeNotice(for agent: RoomAgent) -> String? {
        let ids = pending.filter { routes[$0]?.agentID == agent.id }.sorted()
        let finished = pendingSettled.filter { routes[$0]?.agentID == agent.id }.sorted()
        let stuck = pendingBlocked.filter { blocked[$0].flatMap { routes[$0]?.agentID } == agent.id }.sorted()
        guard !(ids + finished + stuck).isEmpty else { return nil }
        pending.subtract(ids)
        pendingSettled.subtract(finished)
        pendingBlocked.subtract(stuck)
        let work = ids.filter { routes[$0]?.distributing == false }
        let triage = ids.filter { routes[$0]?.distributing == true }
        var lines: [String] = []
        if !triage.isEmpty {
            lines.append("Distribute unassigned tasks \(triage.joined(separator: ", ")). Inspect candidates with ashterm tasks ID and assign each with ashterm tasks ID assign NAME.")
        }
        if !work.isEmpty {
            lines.append("Your assigned tasks: \(work.joined(separator: ", ")). Check each with ashterm tasks ID now. Start todo tasks and resume inProgress tasks, including requested changes. Leave blocked tasks on hold until resolved. Update progress with ashterm tasks ID status inProgress|blocked|done. Before marking a task done, record the outcome with ashterm tasks ID result TEXT.")
        }
        if !stuck.isEmpty {
            lines.append("Blocked subtasks: \(stuck.joined(separator: ", ")). Inspect each with ashterm tasks ID and remove the blocker or reassign it.")
        }
        if !finished.isEmpty {
            lines.append("All subtasks are done for: \(finished.joined(separator: ", ")). Check the real git diff, tests and build of each subtask, return faulty ones with ashterm tasks ID rework TEXT, then integrate and record the result.")
        }
        return lines.joined(separator: " ")
    }
}
