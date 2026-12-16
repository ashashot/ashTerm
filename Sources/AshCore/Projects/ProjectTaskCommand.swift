import Foundation

/// `ashterm tasks …` for room agents: the app hands over the words after `tasks` as a JSON
/// array of strings, and gets back the text to print. Reading is limited to what
/// `ProjectTaskStore.canAccess` lets the caller see, and every change goes through
/// `ProjectTaskStore.save`, which checks the rights again.
public enum ProjectTaskCommand {
    public static let usage = """
        usage: ashterm tasks                       list your tasks
               ashterm tasks ID                    details of a task
               ashterm tasks ID assign NAME|-      assign an agent, or nobody (managers and leads)
               ashterm tasks ID room ROOM_ID|-     move to a room, or to none (managers and leads)
               ashterm tasks ID status todo|inProgress|blocked|done
               ashterm tasks ID title TEXT
               ashterm tasks ID description TEXT
        """

    public static func run(text: String, project: String, roster: Roster,
                           caller: RoomAgent) throws -> (message: String, changed: Bool) {
        guard let data = text.data(using: .utf8), let words = try? JSONDecoder().decode([String].self, from: data) else {
            throw ProjectTaskCommandError.badArguments("The arguments are not a list of words.")
        }
        guard let caller = roster.agents.first(where: { $0.id == caller.id }) else { throw ProjectTaskError.forbidden }
        let tasks = try ProjectTaskStore.load(project: project)
            .filter { ProjectTaskStore.canAccess($0, roster: roster, caller: caller) }
            // Bindings to rooms and agents that are gone are dropped before anything is changed,
            // so they cannot hide a bad command behind a silent clean-up.
            .map { $0.normalized(in: roster) }

        guard let id = words.first else { return (list(tasks, roster: roster), false) }
        // The same answer for a task that does not exist and one the caller may not see.
        guard let task = tasks.first(where: { $0.id == id }) else { throw ProjectTaskError.notFound(id) }
        guard words.count > 1 else { return (details(task, roster: roster, caller: caller), false) }

        let value = words.dropFirst(2).joined(separator: " ")
        var changed = task
        switch words[1] {
        case "assign":
            try requireReassignRights(caller, roster: roster)
            changed.agentID = try agentID(for: value, roster: roster)
        case "room":
            try requireReassignRights(caller, roster: roster)
            guard !value.isEmpty else { throw ProjectTaskCommandError.badArguments("Name a room ID, or - for none.") }
            changed.roomID = value == "-" ? nil : value
        case "status":
            guard let status = ProjectTask.Status.allCases.first(where: { $0.rawValue.lowercased() == value.lowercased() }) else {
                let known = ProjectTask.Status.allCases.map(\.rawValue).joined(separator: ", ")
                throw ProjectTaskCommandError.badArguments("The status is one of: \(known).")
            }
            changed.status = status
        case "title":
            changed.title = value
        case "description":
            changed.description = value
        default:
            throw ProjectTaskCommandError.badArguments("Unknown task command \(words[1]).")
        }
        try ProjectTaskStore.save(changed, project: project, roster: roster, caller: caller, creating: false)
        return ("Task \(id) updated.", true)
    }

    // MARK: - Private

    /// Refused before the argument is read, so a plain agent cannot probe other rooms by the errors.
    private static func requireReassignRights(_ caller: RoomAgent, roster: Roster) throws {
        guard ProjectTaskStore.isManager(caller) || roster.isLead(caller) else { throw ProjectTaskError.forbidden }
    }

    /// The agent called `name`, nobody for "-".
    private static func agentID(for name: String, roster: Roster) throws -> String? {
        guard !name.isEmpty else { throw ProjectTaskCommandError.badArguments("Name an agent, or - for nobody.") }
        if name == "-" { return nil }
        let matches = roster.agents.filter { $0.name.lowercased() == name.lowercased() }
        guard let agent = matches.first else { throw ProjectTaskError.unknownAgent(name) }
        guard matches.count == 1 else { throw ProjectTaskCommandError.badArguments("There are several agents named \(name).") }
        return agent.id
    }

    private static func owner(of task: ProjectTask, roster: Roster) -> String {
        let room = task.roomID.flatMap { id in roster.rooms.first { $0.id == id }?.name ?? id }
        let agent = task.agentID.flatMap { id in roster.agents.first { $0.id == id }?.name }
        return [room, agent.map { "@" + $0 }].compactMap { $0 }.joined(separator: " ")
    }

    private static func list(_ tasks: [ProjectTask], roster: Roster) -> String {
        guard !tasks.isEmpty else { return "No tasks." }
        return tasks.map { task in
            let owner = owner(of: task, roster: roster)
            return "\(task.id)  [\(task.status.rawValue)]  \(oneLine(task.title))" + (owner.isEmpty ? "" : "  (\(owner))")
        }.joined(separator: "\n")
    }

    private static func details(_ task: ProjectTask, roster: Roster, caller: RoomAgent) -> String {
        var lines = ["Task \(task.id): \(oneLine(task.title))",
                     "Status: \(task.status.rawValue)",
                     "Room: " + (task.roomID.map { id in roster.rooms.first { $0.id == id }.map { "\($0.name) (\(id))" } ?? id } ?? "none"),
                     "Agent: " + (task.agentID.flatMap { id in roster.agents.first { $0.id == id }?.name } ?? "nobody")]
        if !task.description.isEmpty { lines.append("Description:\n" + task.description) }
        // Only those who may reassign the task need to know whom it can go to: a manager within
        // the task's scope, a lead within its own room.
        let manager = ProjectTaskStore.isManager(caller)
        if manager || roster.isLead(caller) {
            let scope = manager ? task.roomID : roster.roomID(of: caller)
            let candidates = roster.agents.filter { agent in scope.map { roster.roomID(of: agent) == $0 } ?? true }
            lines.append("Can be assigned to: " + (candidates.isEmpty ? "nobody" : candidates.map { describe($0, roster: roster) }.joined(separator: ", ")))
            let rooms = roster.rooms.filter { room in manager || room.id == roster.roomID(of: caller) }
            lines.append("Rooms: " + rooms.map { "\($0.name) (\($0.id))" }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    /// "name (Role)", with ", paused" when the agent or its room is paused.
    private static func describe(_ agent: RoomAgent, roster: Roster) -> String {
        let role = RoleCatalog.role(id: agent.roleID)?.title ?? agent.roleID
        return "\(agent.name) (\(role)\(roster.isPaused(agent) ? ", paused" : ""))"
    }

    /// Titles are one line in a list, whatever was stored.
    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}

public enum ProjectTaskCommandError: Error, Equatable, LocalizedError {
    case badArguments(String)

    public var errorDescription: String? {
        switch self {
        case .badArguments(let reason): reason + "\n" + ProjectTaskCommand.usage
        }
    }
}
