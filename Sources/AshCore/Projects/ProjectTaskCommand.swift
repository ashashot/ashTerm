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
               ashterm tasks ID result TEXT        record the result, or "" to clear
               ashterm tasks ID rework TEXT        reopen a completed task with requested changes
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
        guard words.count > 1 else { return (details(task, roster: roster, caller: caller, tasks: tasks), false) }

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
        case "rework":
            changed = try task.requestingChanges(value)
        case "result":
            guard words.count > 2 else { throw ProjectTaskCommandError.badArguments("Provide a result or an empty string to clear it.") }
            changed.result = value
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

    private static func details(_ task: ProjectTask, roster: Roster, caller: RoomAgent, tasks: [ProjectTask]) -> String {
        var lines = ["Task \(task.id): \(oneLine(task.title))",
                     "Status: \(task.status.rawValue)",
                     "Room: " + (task.roomID.map { id in roster.rooms.first { $0.id == id }.map { "\($0.name) (\(id))" } ?? id } ?? "none"),
                     "Agent: " + (task.agentID.flatMap { id in roster.agents.first { $0.id == id }?.name } ?? "nobody")]
        if !task.description.isEmpty { lines.append("Description:\n" + task.description) }
        for revision in task.revisions ?? [] {
            if let previous = revision.previousResult { lines.append("Previous result:\n" + previous) }
            lines.append("Requested changes:\n" + revision.request)
        }
        if let result = task.result { lines.append("Result:\n" + result) }
        // Only those who may reassign the task need to know whom it can go to: a manager within
        // the task's scope, a lead within its own room.
        let manager = ProjectTaskStore.isManager(caller)
        if manager || roster.isLead(caller) {
            let scope = manager ? task.roomID : roster.roomID(of: caller)
            let candidates = roster.agents.filter { agent in scope.map { roster.roomID(of: agent) == $0 } ?? true }
            lines.append("Can be assigned to: " + (candidates.isEmpty ? "nobody" : candidates.map { describe($0, roster: roster) }.joined(separator: ", ")))
            let rooms = roster.rooms.filter { room in manager || room.id == roster.roomID(of: caller) }
            lines.append("Rooms: " + rooms.map { "\($0.name) (\($0.id))" }.joined(separator: ", "))
            if let line = recommendation(for: task, among: candidates, roster: roster, tasks: tasks) { lines.append(line) }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Recommendation

    /// How much a task asks of the model that takes it.
    enum Complexity: String { case simple, complex }

    /// Words that point to work which needs a strong model, and to small, local edits.
    private static let complexHints = ["architect", "refactor", "concurren", "race condition", "thread", "mutex", "migrat",
                                       "performance", "optimi", "protocol", "security", "crypto", "algorithm",
                                       "design system", "redesign", "investigat", "debug", "crash", "deadlock",
                                       "архитект", "рефактор", "гонк", "производительн", "оптимиз", "миграц",
                                       "протокол", "безопасн", "алгоритм", "расслед", "отлад", "падени"]
    private static let simpleHints = ["typo", "rename", "copy", "wording", "label", "color", "colour", "icon",
                                      "spacing", "padding", "readme", "comment", "bump", "tweak",
                                      "опечат", "переимен", "текст", "надпис", "цвет", "иконк", "отступ", "коммент"]

    /// A guess from the title and description: long or "hard" wording makes a task complex.
    static func complexity(of task: ProjectTask) -> Complexity {
        let text = (task.title + "\n" + task.description).lowercased()
        var score = 0
        score += complexHints.filter { text.contains($0) }.count * 2
        score -= simpleHints.filter { text.contains($0) }.count
        if task.description.count > 600 { score += 2 } else if task.description.count > 200 { score += 1 }
        return score >= 2 ? .complex : .simple
    }

    /// The model family an agent runs on, as far as its model and preset tell.
    private enum Tier { case strong, balanced, light, unknown }

    private static func tier(of agent: RoomAgent) -> Tier {
        let model = (agent.model ?? "").lowercased()
        if model.contains("opus") || model.contains("fable") { return .strong }
        if model.contains("sonnet") { return .balanced }
        if model.contains("haiku") || agent.presetID.lowercased().contains("local") { return .light }
        return .unknown
    }

    private static func tierName(_ tier: Tier) -> String? {
        switch tier {
        case .strong: "strong model"
        case .balanced: "Sonnet"
        case .light: "light model"
        case .unknown: nil
        }
    }

    /// How well a model suits a task: Sonnet for simple work, Opus (or Fable) for complex work.
    private static func fit(_ tier: Tier, _ complexity: Complexity) -> Int {
        switch (complexity, tier) {
        case (.complex, .strong), (.simple, .balanced): 3
        case (.complex, .balanced), (.complex, .unknown), (.simple, .unknown), (.simple, .light): 2
        case (.simple, .strong): 1
        case (.complex, .light): 0
        }
    }

    /// What a task asks for, so it goes to an agent whose role does that kind of work.
    enum Work { case code, design, docs }

    /// What an agent's role does, from its ID and (for built-in roles) its title.
    enum Skill { case code, design, docs, review, manager, other }

    private static let designHints = ["design", "mockup", "wireframe", "figma", "layout", "palette", "typography",
                                      "дизайн", "макет", "прототип", "палитр", "типограф", "вёрстк"]
    private static let docsHints = ["readme", "documentation", "docs", "changelog", "guide",
                                    "документац", "инструкц", "руководств"]

    static func work(of task: ProjectTask) -> Work {
        let text = (task.title + "\n" + task.description).lowercased()
        if designHints.contains(where: text.contains) { return .design }
        if docsHints.contains(where: text.contains) { return .docs }
        return .code
    }

    static func skill(of agent: RoomAgent) -> Skill {
        if ProjectTaskStore.isManager(agent) { return .manager }
        let text = (agent.roleID + " " + (RoleCatalog.role(id: agent.roleID)?.title ?? "")).lowercased()
        func has(_ words: [String]) -> Bool { words.contains(where: text.contains) }
        if has(["design", "дизайн", "ux", "ui-"]) { return .design }
        if has(["review", "qa", "test", "ревью", "ревьюер", "тест"]) { return .review }
        if has(["docs", "writer", "документ", "писател"]) { return .docs }
        if has(["developer", "engineer", "backend", "frontend", "devops", "architect", "programmer", "coder",
                "разработ", "программ", "архитект", "инженер"]) { return .code }
        return .other
    }

    /// The roles that may take the work, best first. Code never goes to a designer, nor a
    /// design to a developer; a review goes to reviewers, then to those who do the work.
    private static func eligibleSkills(for work: Work, review: Bool) -> [[Skill]] {
        switch (work, review) {
        case (.code, false): [[.code]]
        case (.design, false): [[.design]]
        case (.docs, false): [[.docs], [.code]]
        case (.code, true): [[.review], [.code]]
        case (.design, true): [[.design], [.review]]
        case (.docs, true): [[.review, .docs], [.code]]
        }
    }

    /// The prefix of a review task's description, followed by the reviewed task's ID.
    static let reviewMarker = "Review of task "
    /// Every prefix a review has been written with, the current one first: earlier drafts
    /// wrote "Review task ID — title", and they must not get reviews of their own either.
    private static let reviewMarkers = [reviewMarker, "Review task "]

    /// The task a review task reviews, nil for any other task.
    static func reviewedTaskID(of task: ProjectTask) -> String? {
        guard let marker = reviewMarkers.first(where: task.description.hasPrefix) else { return nil }
        let id = String(task.description.dropFirst(marker.count).prefix(8))
        return id.count == 8 && id.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) ? id : nil
    }

    /// The agents that suit `task`, best first, with the open tasks each already has: by role,
    /// then by how well the model fits the task's complexity, then by load. Paused agents,
    /// managers and `excluding` are left out; empty when nobody suits it.
    static func rankedCandidates(for task: ProjectTask, among candidates: [RoomAgent], roster: Roster,
                                 tasks: [ProjectTask], excluding: Set<String> = [],
                                 workOf reviewed: ProjectTask? = nil) -> [(agent: RoomAgent, load: Int)] {
        let complexity = complexity(of: reviewed ?? task)
        let work = work(of: reviewed ?? task)
        let available = candidates.filter { !roster.isPaused($0) && !excluding.contains($0.id) }
        func load(_ agent: RoomAgent) -> Int {
            tasks.filter { $0.id != task.id && $0.agentID == agent.id && $0.status != .done }.count
        }
        for skills in eligibleSkills(for: work, review: reviewed != nil) {
            let pool = available.filter { skills.contains(skill(of: $0)) }
            guard !pool.isEmpty else { continue }
            return pool.map { (agent: $0, fit: fit(tier(of: $0), complexity), load: load($0)) }
                .sorted { lhs, rhs in
                    let left = lhs.fit * 2 - lhs.load, right = rhs.fit * 2 - rhs.load
                    if left != right { return left > right }
                    if lhs.load != rhs.load { return lhs.load < rhs.load }
                    return lhs.agent.name < rhs.agent.name
                }
                .map { (agent: $0.agent, load: $0.load) }
        }
        return []
    }

    /// Whom the task would best go to, with how to apply it. Only a suggestion: nothing is
    /// assigned until a manager or lead runs `assign` themselves. The load counts only open
    /// tasks the caller can see.
    static func recommendation(for task: ProjectTask, among candidates: [RoomAgent],
                               roster: Roster, tasks: [ProjectTask]) -> String? {
        guard task.status != .done else { return nil }
        let reviewed = reviewedTaskID(of: task).flatMap { id in tasks.first { $0.id == id } }
        let author = reviewed?.agentID.map { Set([$0]) } ?? []
        guard let best = rankedCandidates(for: task, among: candidates, roster: roster, tasks: tasks,
                                          excluding: author, workOf: reviewed).first else { return nil }
        let complexity = complexity(of: reviewed ?? task)
        let reasons = ["\(complexity.rawValue) task", tierName(tier(of: best.agent)),
                       best.load == 1 ? "1 open task" : "\(best.load) open tasks"].compactMap { $0 }
        let reason = reasons.joined(separator: ", ")
        if best.agent.id == task.agentID { return "Recommended: keep \(best.agent.name) (\(reason))" }
        return "Recommended: \(best.agent.name) (\(reason)); apply with: ashterm tasks \(task.id) assign \(best.agent.name)"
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
