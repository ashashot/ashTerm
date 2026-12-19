import Foundation

/// One task of a project: what to do, which room and agent it belongs to, and how far it got.
public struct ProjectTask: Identifiable, Codable, Equatable, Sendable {
    public enum Status: String, CaseIterable, Codable, Sendable {
        case todo
        case inProgress
        case blocked
        case done

        public var label: String {
            switch self {
            case .todo: "To Do"
            case .inProgress: "In Progress"
            case .blocked: "Blocked"
            case .done: "Done"
            }
        }
    }

    /// Short, file- and shell-safe: eight lowercase hex characters.
    public let id: String
    public var title: String
    public var description: String
    public var result: String?
    /// When the task was closed, set by the store. Missing in tasks closed by earlier versions.
    public fileprivate(set) var completedAt: Date?

    /// How long a done task stays in the list unless the project says otherwise.
    public static let defaultArchiveDays = 30
    public static let archiveDaysRange = 1...365

    /// The project's setting in UserDefaults; 0 never archives.
    public static func archiveDaysKey(_ project: String) -> String { "taskArchiveDays:" + project }

    /// Whether the task has been done for `days` or longer. Computed only: nothing is moved or removed.
    /// Order of task lists: the open tasks first, the newest on top, then the done ones, the last
    /// closed on top. Editing a task does not move it.
    public static func precedes(_ a: ProjectTask, _ b: ProjectTask) -> Bool {
        if (a.status == .done) != (b.status == .done) { return b.status == .done }
        func date(_ task: ProjectTask) -> Date {
            task.status == .done ? task.completedAt ?? task.updatedAt : task.createdAt
        }
        return date(a) == date(b) ? a.id < b.id : date(a) > date(b)
    }

    public func isArchived(afterDays days: Int, at now: Date) -> Bool {
        guard status == .done, days > 0 else { return false }
        let days = min(days, Self.archiveDaysRange.upperBound)
        return now.timeIntervalSince(completedAt ?? updatedAt) >= Double(days) * 86_400
    }

    public struct Revision: Codable, Equatable, Sendable {
        public let previousResult: String?
        public let request: String
    }

    // Optional so tasks created before revision history still decode.
    public private(set) var revisions: [Revision]?

    /// How many attempts the task took: the first one, plus every requested change since.
    public var attempts: Int { (revisions?.count ?? 0) + 1 }

    public func requestingChanges(_ text: String) throws -> Self {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard status == .done, !request.isEmpty else { throw ProjectTaskError.invalidRevision }
        guard request.count <= ProjectTaskStore.maxDescriptionLength else { throw ProjectTaskError.descriptionTooLong }
        var next = self
        next.revisions = (revisions ?? []) + [Revision(previousResult: result, request: request)]
        next.result = nil
        next.completedAt = nil
        next.status = .todo
        return next
    }

    public var requirements: String {
        ([description] + (revisions ?? []).map { "Requested changes:\n" + $0.request })
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The room the task belongs to; `nil` for a task of the whole project.
    public var roomID: String?
    /// The agent doing the task; `nil` while nobody is assigned.
    public var agentID: String?
    /// The user keeps the task without an agent: nothing assigns it, and no one is asked to, until
    /// the user picks somebody. `nil` in tasks that take any agent, and in all with one.
    public var staysUnassigned: Bool?
    /// The role the task calls for, so the orchestrator can pick a matching agent and model;
    /// `nil` when any suitable role will do. Optional so tasks created before orchestration
    /// still decode.
    public var roleID: String?
    /// Ids of tasks that must be done before an agent starts this one. An id that is no longer
    /// in the list holds nothing back.
    public var dependencies: [String]?
    /// Absolute paths of files attached to the task. Optional so older tasks still decode.
    public var attachments: [String]?
    /// The task this one is a part of, set once by `ashterm tasks ID child`.
    public internal(set) var parentID: String?
    public var status: Status
    public let createdAt: Date
    public var updatedAt: Date

    public init(title: String, description: String = "", roomID: String? = nil, agentID: String? = nil,
                roleID: String? = nil, dependencies: [String]? = nil,
                status: ProjectTask.Status = .todo, staysUnassigned: Bool = false) {
        id = Self.makeID()
        self.title = title
        self.description = description
        self.roomID = roomID
        self.agentID = agentID
        self.roleID = roleID
        self.dependencies = dependencies
        self.status = status
        self.staysUnassigned = staysUnassigned ? true : nil
        createdAt = Date()
        updatedAt = createdAt
    }

    static func makeID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }

    /// The same task without bindings to rooms and agents that are gone, and without an agent
    /// that has moved to another room than the task's.
    public func normalized(in roster: Roster) -> ProjectTask {
        var task = self
        if let roomID, !roster.rooms.contains(where: { $0.id == roomID }) { task.roomID = nil }
        if let agentID {
            if let agent = roster.agents.first(where: { $0.id == agentID }) {
                if let room = task.roomID, roster.roomID(of: agent) != room { task.agentID = nil }
            } else {
                task.agentID = nil
            }
        }
        return task
    }
}

public enum ProjectTaskError: Error, Equatable, LocalizedError {
    case invalidID
    case emptyTitle
    case invalidRevision
    case titleTooLong
    case descriptionTooLong
    case resultTooLong
    case unknownRoom(String)
    case unknownAgent(String)
    case agentNotInRoom(agentID: String, roomID: String)
    case notFound(String)
    case alreadyExists(String)
    case forbidden
    /// Why the project's rules keep an agent from this step right now.
    case notAllowedNow(String)

    public var errorDescription: String? {
        switch self {
        case .invalidID: "The task ID is not valid."
        case .invalidRevision: "Describe the changes needed for a completed task."
        case .emptyTitle: "The task needs a title."
        case .titleTooLong: "The task title is longer than \(ProjectTaskStore.maxTitleLength) characters."
        case .descriptionTooLong: "The task description is longer than \(ProjectTaskStore.maxDescriptionLength) characters."
        case .resultTooLong: "The task result is longer than \(ProjectTaskStore.maxResultLength) characters."
        case .unknownRoom(let id): "There is no room \(id)."
        case .unknownAgent(let id): "There is no agent \(id)."
        case .agentNotInRoom(let agent, let room): "Agent \(agent) is not in room \(room)."
        case .notFound(let id): "There is no task \(id)."
        case .alreadyExists(let id): "Task \(id) already exists."
        case .forbidden: "You may not change this task."
        case .notAllowedNow(let reason): reason
        }
    }
}

/// The tasks of a project in `.ashterm/tasks.json`, and who may see, change and receive them.
///
/// Rights: the user (`caller == nil`) and agents with the project-manager role reach every task;
/// a lead reaches the tasks of its room and those bound to no room and no agent; any agent
/// reaches the tasks assigned to it. Only managers and leads create tasks and change their room
/// or agent, and a lead only within its reach.
public enum ProjectTaskStore {
    public static let managerRoleID = "project-manager"
    public static let maxTitleLength = 200
    public static let maxDescriptionLength = 10_000
    public static let maxResultLength = 10_000

    public static func url(for project: String) -> URL {
        RoomStore.directory(for: project).appendingPathComponent("tasks.json")
    }

    static func lockURL(for project: String) -> URL {
        RoomStore.directory(for: project).appendingPathComponent("tasks.lock")
    }

    /// All tasks of the project; none when there is no file yet. A damaged file throws
    /// rather than reading as empty, so a later save cannot wipe it.
    public static func load(project: String) throws -> [ProjectTask] {
        let data: Data
        do {
            data = try Data(contentsOf: url(for: project))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return try decoder.decode([ProjectTask].self, from: data)
    }

    /// Creates (`creating`) or replaces a task after checking it and the caller's rights.
    /// Reading and writing happen under a file lock, and the file is replaced atomically.
    /// - Parameter active: IDs of the agents running now; only they get work automatically.
    ///   Nil when that is not known, and then any agent may.
    public static func save(_ task: ProjectTask, project: String, roster: Roster, caller: RoomAgent?,
                            creating: Bool, capacity: [String: ProjectTaskCommand.ProviderCapacity] = [:],
                            active: Set<String>? = nil, roles: [AgentRole] = RoleCatalog.builtin) throws {
        var task = task
        let caller = try resolve(caller, in: roster)
        // Rights come first, so a refused caller learns nothing about rooms and agents.

        try ProjectAvailability.createMetadataDirectory(RoomStore.directory(for: project), project: project)
        try withLock(project: project) {
            var tasks = try load(project: project)
            let index = tasks.firstIndex { $0.id == task.id }
            if creating {
                guard index == nil else { throw ProjectTaskError.alreadyExists(task.id) }
                if let caller {
                    guard isManager(caller) || roster.isLead(caller), canAccess(task, roster: roster, caller: caller)
                    else { throw ProjectTaskError.forbidden }
                }
                if let parentID = task.parentID {
                    try checkSubtask(task, of: parentID, project: project, tasks: tasks, roster: roster, caller: caller)
                }
                try validate(&task, roster: roster)
                if task.agentID == nil, task.staysUnassigned != true, isEnabled(autoAssignKey, project: project),
                   let agent = autoAssignee(for: task, roster: roster, caller: caller, tasks: tasks, capacity: capacity,
                                               active: active) {
                    task.agentID = agent.id
                    try validate(&task, roster: roster)
                }
                task.updatedAt = Date()
                task.completedAt = task.status == .done ? task.updatedAt : nil
                tasks.append(task)
            } else {
                guard let index else { throw ProjectTaskError.notFound(task.id) }
                let old = tasks[index]
                // Bindings left as they were stored lose what has been removed since, so an
                // agent can still update a task whose room or agent is gone.
                let current = old.normalized(in: roster)
                if task.roomID == old.roomID && task.agentID == old.agentID {
                    task.roomID = current.roomID
                    task.agentID = current.agentID
                }
                if let caller {
                    guard canAccess(old, roster: roster, caller: caller) else { throw ProjectTaskError.forbidden }
                    if current.roomID != task.roomID || current.agentID != task.agentID {
                        guard isManager(caller) || roster.isLead(caller), canAccess(task, roster: roster, caller: caller)
                        else { throw ProjectTaskError.forbidden }
                    }
                    // Only the user lifts their own hold.
                    task.staysUnassigned = old.staysUnassigned
                    if old.staysUnassigned == true, task.agentID != nil {
                        throw ProjectTaskError.notAllowedNow("The user keeps task \(task.id) unassigned. Only the user can choose its agent.")
                    }
                }
                try validate(&task, roster: roster)
                task.parentID = old.parentID
                if caller != nil, task.status != old.status {
                    try checkProgress(of: task, project: project, tasks: tasks)
                }
                if (task.revisions?.count ?? 0) > (old.revisions?.count ?? 0), task.agentID == current.agentID,
                   DelegationPolicy(project: project).mode != .single,
                   let stronger = escalation(of: task, roster: roster, tasks: tasks, capacity: capacity, active: active, roles: roles) {
                    task.agentID = stronger.id
                }
                task = ProjectTask(keeping: task, createdAt: old.createdAt)
                task.updatedAt = Date()
                // Editing a done task keeps the day it was closed; an older one gets it from
                // its last change before this edit.
                task.completedAt = task.status != .done ? nil
                    : old.status == .done ? old.completedAt ?? old.updatedAt : task.updatedAt
                tasks[index] = task
                if old.status != .done, task.status == .done, isEnabled(autoReviewKey, project: project),
                   let review = review(of: task, roster: roster, caller: caller, tasks: tasks, capacity: capacity, active: active) {
                    tasks.append(review)
                }
                // Release the tasks that were waiting for this one: a dependency that is now
                // done no longer holds them, so an unassigned task that only waited for this
                // one gets its assignee here.
                if old.status != .done, task.status == .done, isEnabled(autoAssignKey, project: project) {
                    for waiting in tasks.indices where tasks[waiting].agentID == nil && tasks[waiting].staysUnassigned != true
                        && tasks[waiting].status == .todo {
                        guard let deps = tasks[waiting].dependencies, deps.contains(task.id),
                              // The app releases it, whoever closed the dependency: a worker could
                              // only pass it to itself.
                              let agent = autoAssignee(for: tasks[waiting], roster: roster, caller: nil,
                                                       tasks: tasks, capacity: capacity, active: active) else { continue }
                        tasks[waiting].agentID = agent.id
                        tasks[waiting].updatedAt = Date()
                    }
                }
            }
            try encoder.encode(tasks).write(to: url(for: project), options: .atomic)
        }
        RoomStore.ignoreInGit(project)
    }

    /// Whether `caller` may see and change the task.
    public static func canAccess(_ task: ProjectTask, roster: Roster, caller: RoomAgent) -> Bool {
        guard let caller = roster.agents.first(where: { $0.id == caller.id }) else { return false }
        if isManager(caller) { return true }
        let task = task.normalized(in: roster)
        if let agentID = task.agentID, agentID == caller.id { return true }
        guard roster.isLead(caller) else { return false }
        guard let room = room(of: task, roster: roster) else { return task.agentID == nil }
        return room == roster.roomID(of: caller)
    }

    /// Whom to tell about the task: its agent; without one, the project manager, then the lead
    /// of its room, or the first lead of the project for a task without a room. Nobody for a
    /// finished task and for one the user keeps unassigned.
    public static func recipient(for task: ProjectTask, roster: Roster) -> RoomAgent? {
        guard task.status != .done else { return nil }
        let task = task.normalized(in: roster)
        if let agentID = task.agentID, let agent = roster.agents.first(where: { $0.id == agentID }) { return agent }
        guard task.staysUnassigned != true else { return nil }
        if let manager = roster.agents.first(where: { isManager($0) && !roster.isPaused($0) })
            ?? roster.agents.first(where: isManager) {
            return manager
        }
        if let roomID = task.roomID { return roster.lead(of: roomID) }
        let leads = roster.rooms.compactMap { roster.lead(of: $0.id) }
        return leads.first { !roster.isPaused($0) } ?? leads.first
    }

    // MARK: - Subtasks

    /// The parent must be open and within the caller's reach; agents also keep to the project's
    /// delegation settings and to the budget of everything above.
    private static func checkSubtask(_ task: ProjectTask, of parentID: String, project: String, tasks: [ProjectTask],
                                     roster: Roster, caller: RoomAgent?) throws {
        guard let parent = tasks.first(where: { $0.id == parentID }),
              caller.map({ canAccess(parent, roster: roster, caller: $0) }) ?? true
        else { throw ProjectTaskError.notFound(parentID) }
        guard parent.status != .done, parent.status != .blocked else {
            throw ProjectTaskError.notAllowedNow("Task \(parentID) is \(parent.status.rawValue): it takes no new subtasks.")
        }
        for id in task.dependencies ?? [] where !tasks.contains(where: { $0.id == id && $0.parentID == parentID }) {
            throw ProjectTaskError.notAllowedNow("Dependency \(id) is not a subtask of \(parentID).")
        }
        guard caller != nil else { return }
        let policy = DelegationPolicy(project: project)
        switch policy.mode {
        case .team: break
        case .auto where ProjectTaskCommand.complexity(of: parent) == .complex: break
        case .auto: throw ProjectTaskError.notAllowedNow("Task \(parentID) looks simple: one agent does it without subtasks.")
        case .single: throw ProjectTaskError.notAllowedNow("This project works in single-agent mode, without subtasks.")
        }
        let tree = TaskBudgetTree(tasks: tasks)
        guard tree.lineage(parentID).count <= policy.depth else {
            throw ProjectTaskError.notAllowedNow("The delegation depth limit (\(policy.depth)) is reached.")
        }
        guard tree.hasCapacity(parentID, project: project) else { throw budgetReached }
    }

    private static let budgetReached = ProjectTaskError.notAllowedNow(
        "The API budget of this task or of a task above it is used up. Ask the user to raise it.")

    /// What an agent must wait for before it starts or closes the task.
    private static func checkProgress(of task: ProjectTask, project: String, tasks: [ProjectTask]) throws {
        guard task.status == .inProgress || task.status == .done else { return }
        let waiting = unfinishedDependencies(of: task, in: tasks)
        guard waiting.isEmpty else {
            throw ProjectTaskError.notAllowedNow("Finish these tasks first: \(waiting.joined(separator: ", ")).")
        }
        if task.status == .done {
            let open = tasks.filter { $0.parentID == task.id && $0.status != .done }.map(\.id)
            guard open.isEmpty else {
                throw ProjectTaskError.notAllowedNow("Finish the subtasks first: \(open.joined(separator: ", ")).")
            }
            return
        }
        guard TaskBudgetTree(tasks: tasks).hasCapacity(task.id, project: project) else { throw budgetReached }
        guard let parentID = task.parentID else { return }
        let limit = DelegationPolicy(project: project).parallel
        guard tasks.filter({ $0.parentID == parentID && $0.id != task.id && $0.status == .inProgress }).count < limit else {
            throw ProjectTaskError.notAllowedNow("\(limit) subtasks of \(parentID) are in progress already, the project's limit.")
        }
    }

    static func unfinishedDependencies(of task: ProjectTask, in tasks: [ProjectTask]) -> [String] {
        guard let ids = task.dependencies else { return [] }
        return ids.filter { id in tasks.contains { $0.id == id && $0.status != .done } }
    }

    /// Who takes over a task sent back once too often: an agent of the same scope and kind of
    /// work on a stronger model. Nil while the assignee has attempts left or nobody is stronger.
    private static func escalation(of task: ProjectTask, roster: Roster, tasks: [ProjectTask],
                                   capacity: [String: ProjectTaskCommand.ProviderCapacity],
                                   active: Set<String>?, roles: [AgentRole]) -> RoomAgent? {
        guard let agent = task.agentID.flatMap({ id in roster.agents.first { $0.id == id } }) else { return nil }
        let role = roles.first { $0.id == agent.roleID }
        guard (task.revisions?.count ?? 0) >= role?.effectiveMaxAttempts ?? AgentRole.defaultMaxAttempts else { return nil }
        let scope = task.roomID ?? roster.roomID(of: agent)
        return ProjectTaskCommand.strongerCandidate(than: agent, for: task,
                                                    among: roster.agents.filter { roster.roomID(of: $0) == scope },
                                                    roster: roster, tasks: tasks, capacity: capacity, active: active)
    }

    // MARK: - Automation

    /// UserDefaults keys, followed by the project's path: when on, a new task without an agent
    /// gets the best suited one, and a task that is done gets a review task for another agent.
    static let autoAssignKey = "autoAssign:"
    static let autoReviewKey = "autoReview:"

    static func isEnabled(_ key: String, project: String) -> Bool {
        UserDefaults.standard.bool(forKey: key + project)
    }

    /// Whom a new task goes to on its own: the best suited agent of its room (of the caller's
    /// room for a lead's task without one), and only one the caller could have assigned by
    /// hand and that runs now. Nil leaves the task for a manager or lead to assign.
    private static func autoAssignee(for task: ProjectTask, roster: Roster, caller: RoomAgent?, tasks: [ProjectTask],
                                     capacity: [String: ProjectTaskCommand.ProviderCapacity],
                                     active: Set<String>?) -> RoomAgent? {
        // A task waits for its dependencies before it is assigned. A dependency that is gone
        // (deleted or never made) does not hold, so the task is never stuck on a missing one.
        guard unfinishedDependencies(of: task, in: tasks).isEmpty else { return nil }
        let scope = task.roomID ?? caller.flatMap { isManager($0) ? nil : roster.roomID(of: $0) }
        let candidates = roster.agents.filter { agent in
            guard scope.map({ roster.roomID(of: agent) == $0 }) ?? true else { return false }
            var assigned = task
            assigned.agentID = agent.id
            return caller.map { canAccess(assigned, roster: roster, caller: $0) } ?? true
        }
        // A task that names a role is best served by an agent of that role. With none of those
        // in reach it still goes to the best other fit, so auto-assignment never stalls a task
        // for a role that does not exist yet.
        let suited = task.roleID.flatMap { roleID in
            let matching = candidates.filter { $0.roleID == roleID && active?.contains($0.id) ?? true }
            return matching.isEmpty ? nil : matching
        } ?? candidates
        let visible = tasks.map { $0.normalized(in: roster) }
        let reviewed = ProjectTaskCommand.reviewedTaskID(of: task).flatMap { id in visible.first { $0.id == id } }
        return ProjectTaskCommand.bestCandidate(for: task, among: suited, roster: roster, tasks: visible,
                                                excluding: Set([reviewed?.agentID].compactMap { $0 }),
                                                workOf: reviewed, capacity: capacity, active: active)?.agent
    }

    /// A review task for `task`, which has just been done: in its room, for another agent than
    /// the one who did it, or for nobody when no one suits. A task without a room keeps its
    /// review in the room of a lead who finished it, so it never reaches a room the caller
    /// cannot. Nil for a review itself (so reviews never chain) and when this round of the
    /// task already has a review, even a finished one.
    private static func review(of task: ProjectTask, roster: Roster, caller: RoomAgent?,
                               tasks: [ProjectTask], capacity: [String: ProjectTaskCommand.ProviderCapacity],
                               active: Set<String>?) -> ProjectTask? {
        let round = task.revisions?.count ?? 0
        let marker = ProjectTaskCommand.reviewMarker + "\(task.id) (revision \(round))."
        guard ProjectTaskCommand.reviewedTaskID(of: task) == nil,
              !tasks.contains(where: {
                  round == 0 ? ProjectTaskCommand.reviewedTaskID(of: $0) == task.id : $0.description.hasPrefix(marker)
              }) else { return nil }
        let room = room(of: task, roster: roster)
            ?? caller.flatMap { isManager($0) ? nil : roster.roomID(of: $0) }
        let title = String(("Review: " + task.title).prefix(maxTitleLength))
        var review = ProjectTask(title: title, description: reviewDescription(for: task, roster: roster), roomID: room)
        while tasks.contains(where: { $0.id == review.id }) {
            review = ProjectTask(title: title, description: review.description, roomID: room)
        }
        let candidates = roster.agents.filter { agent in room.map { roster.roomID(of: agent) == $0 } ?? true }
        let best = ProjectTaskCommand.bestCandidate(for: review, among: candidates, roster: roster,
                                                         tasks: tasks.map { $0.normalized(in: roster) },
                                                         excluding: Set([task.agentID].compactMap { $0 }),
                                                         workOf: task, capacity: capacity, active: active)
        review.agentID = best?.agent.id
        return (try? validate(&review, roster: roster)).map { review }
    }

    /// What the reviewer needs: which task, whose worktree to look at, what to do, and the
    /// task's own requirements, cut so the whole stays within the description limit.
    private static func reviewDescription(for task: ProjectTask, roster: Roster) -> String {
        let author = task.agentID.flatMap { id in roster.agents.first { $0.id == id } }
        var lines = [reviewHeader(for: task)]
        if let author { lines.append("Done by \(author.name)." + (author.worktree ? " Author’s worktree: \(author.directory)" : "")) }
        lines.append("Check the changes independently against the requirements and run the relevant tests. "
            + "Report findings with file locations, test results and any remaining risks. Leave the code unchanged.")
        return reviewText(lines, for: task)
    }

    /// The first line of a review task. It names the round of rework, so that a reworked task
    /// can be reviewed again.
    public static func reviewHeader(for task: ProjectTask) -> String {
        let round = task.revisions?.count ?? 0
        return ProjectTaskCommand.reviewMarker + task.id + (round > 0 ? " (revision \(round))" : "") + ". " + task.title
    }

    /// `intro` followed by the task's requirements and result, within the description limit.
    /// When they do not fit, the latest requested changes and the result are kept; the
    /// description and earlier requests are cut first.
    public static func reviewText(_ intro: [String], for task: ProjectTask) -> String {
        let revisions = task.revisions ?? []
        let latest = revisions.last.map { "Requested changes:\n" + $0.request } ?? ""
        let earlier = ([task.description] + revisions.dropLast().map { "Requested changes:\n" + $0.request })
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        let result = task.result ?? ""

        let text = intro.joined(separator: "\n\n")
        // Room left for the three parts after the headings and separators that will be written.
        var headings = ""
        if !(earlier + latest).isEmpty { headings += "\n\nRequirements:\n" }
        if !earlier.isEmpty && !latest.isEmpty { headings += "\n\n" }
        if !result.isEmpty { headings += "\n\nResult:\n" }
        let room = max(maxDescriptionLength - text.count - headings.count, 0)
        // The latest request and the result share the room evenly when neither leaves any over.
        let keptLatest = cut(latest, to: max(room - result.count, room / 2))
        let keptResult = cut(result, to: room - keptLatest.count)
        let keptEarlier = cut(earlier, to: room - keptLatest.count - keptResult.count)

        var parts = [text]
        let requirements = [keptEarlier, keptLatest].filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !requirements.isEmpty { parts.append("Requirements:\n" + requirements) }
        if !keptResult.isEmpty { parts.append("Result:\n" + keptResult) }
        return String(parts.joined(separator: "\n\n").prefix(maxDescriptionLength))
    }

    private static func cut(_ text: String, to length: Int) -> String {
        guard text.count > length else { return text }
        return length > 0 ? String(text.prefix(length - 1)) + "…" : ""
    }

    // MARK: - Private

    static func isManager(_ agent: RoomAgent) -> Bool { agent.roleID == managerRoleID }

    /// The room the task belongs to: its own, or its agent's.
    static func room(of task: ProjectTask, roster: Roster) -> String? {
        if let roomID = task.roomID { return roomID }
        guard let agentID = task.agentID, let agent = roster.agents.first(where: { $0.id == agentID }) else { return nil }
        return roster.roomID(of: agent)
    }

    /// The caller as the roster knows it, so a stale or made-up copy grants nothing.
    private static func resolve(_ caller: RoomAgent?, in roster: Roster) throws -> RoomAgent? {
        guard let caller else { return nil }
        guard let known = roster.agents.first(where: { $0.id == caller.id }) else { throw ProjectTaskError.forbidden }
        return known
    }

    private static func validate(_ task: inout ProjectTask, roster: Roster) throws {
        guard task.id.count == 8, task.id.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {
            throw ProjectTaskError.invalidID
        }
        task.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        task.description = task.description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.title.isEmpty else { throw ProjectTaskError.emptyTitle }
        guard task.title.count <= maxTitleLength else { throw ProjectTaskError.titleTooLong }
        if let result = task.result?.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard result.count <= maxResultLength else { throw ProjectTaskError.resultTooLong }
            task.result = result.isEmpty ? nil : result
        }
        guard task.description.count <= maxDescriptionLength else { throw ProjectTaskError.descriptionTooLong }
        if let roomID = task.roomID, !roster.rooms.contains(where: { $0.id == roomID }) {
            throw ProjectTaskError.unknownRoom(roomID)
        }
        if let agentID = task.agentID {
            guard let agent = roster.agents.first(where: { $0.id == agentID }) else {
                throw ProjectTaskError.unknownAgent(agentID)
            }
            if let roomID = task.roomID, roster.roomID(of: agent) != roomID {
                throw ProjectTaskError.agentNotInRoom(agentID: agentID, roomID: roomID)
            }
            task.staysUnassigned = nil
        }
        if let role = task.roleID?.trimmingCharacters(in: .whitespacesAndNewlines) {
            task.roleID = role.isEmpty ? nil : role
        }
        // A missing dependency is kept, but a task never depends on itself and repeats are dropped.
        if let deps = task.dependencies {
            var seen = Set<String>()
            let cleaned = deps
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != task.id && seen.insert($0).inserted }
            task.dependencies = cleaned.isEmpty ? nil : cleaned
        }
    }

    /// Runs `body` holding an exclusive lock, so two processes cannot lose each other's changes.
    private static func withLock<T>(project: String, _ body: () throws -> T) throws -> T {
        let descriptor = open(lockURL(for: project).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

private extension ProjectTask {
    /// `task` with the creation date it was first stored with, which a caller cannot rewrite.
    init(keeping task: ProjectTask, createdAt: Date) {
        id = task.id
        title = task.title
        description = task.description
        result = task.result
        completedAt = task.completedAt
        revisions = task.revisions
        roomID = task.roomID
        agentID = task.agentID
        staysUnassigned = task.staysUnassigned
        roleID = task.roleID
        dependencies = task.dependencies
        attachments = task.attachments
        parentID = task.parentID
        status = task.status
        self.createdAt = createdAt
        updatedAt = task.updatedAt
    }
}
