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

    public init() {}

    public mutating func update(_ tasks: [ProjectTask], roster: Roster) {
        var next: [String: Route] = [:]
        for task in tasks {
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
    }

    public func hasPending(for agent: RoomAgent) -> Bool {
        pending.contains { routes[$0]?.agentID == agent.id }
    }

    public mutating func takeNotice(for agent: RoomAgent) -> String? {
        let ids = pending.filter { routes[$0]?.agentID == agent.id }.sorted()
        guard !ids.isEmpty else { return nil }
        pending.subtract(ids)
        let work = ids.filter { routes[$0]?.distributing == false }
        let triage = ids.filter { routes[$0]?.distributing == true }
        var lines: [String] = []
        if !triage.isEmpty {
            lines.append("Distribute unassigned tasks \(triage.joined(separator: ", ")). Inspect candidates with ashterm tasks ID and assign each with ashterm tasks ID assign NAME.")
        }
        if !work.isEmpty {
            lines.append("Your assigned tasks: \(work.joined(separator: ", ")). Check each with ashterm tasks ID now. Start todo tasks and resume inProgress tasks, including requested changes. Leave blocked tasks on hold until resolved. Update progress with ashterm tasks ID status inProgress|blocked|done. Before marking a task done, record the outcome with ashterm tasks ID result TEXT.")
        }
        return lines.joined(separator: " ")
    }
}
