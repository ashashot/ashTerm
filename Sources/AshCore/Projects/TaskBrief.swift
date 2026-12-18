import Foundation

/// What `ashterm tasks ID child JSON` takes: everything the assignee needs and nothing else.
/// Paths and commands are text for the agent to read, the app never runs them.
struct TaskBrief: Decodable {
    let goal: String
    let roleID: String
    let acceptance: [String]
    var paths: [String]?
    var context: String?
    var constraints: [String]?
    var dependencyIDs: [String]?
    var checks: [String]?

    /// The subtask's description. The role and dependencies are fields of the task itself.
    var description: String {
        TaskText.sections(context, [("Files", paths), ("Constraints", constraints),
                                    ("Acceptance", acceptance), ("Verification commands", checks)])
    }
}

/// What `ashterm tasks ID report JSON` takes; it becomes the task's result.
struct TaskReport: Decodable {
    let result: String
    var changedFiles: [String]?
    var checks: [String]?
    var errors: [String]?
    var blockers: [String]?

    /// Says outright that no checks were reported, so nobody takes silence for success.
    var rendered: String {
        TaskText.sections(result, [("Changed files", changedFiles),
                                   ("Performed checks", checks?.isEmpty == false ? checks : ["none reported"]),
                                   ("Errors", errors), ("Blockers", blockers)])
    }
}

private enum TaskText {
    static func sections(_ intro: String?, _ lists: [(label: String, values: [String]?)]) -> String {
        let intro = (intro ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ([intro] + lists.compactMap { label, values in
            guard let values, !values.isEmpty else { return nil }
            return label + ":\n" + values.map { "- " + $0 }.joined(separator: "\n")
        }).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// How far a project lets agents split tasks. The values live in UserDefaults under these
/// keys; the user is never held back by them, only agents are.
public struct DelegationPolicy: Equatable, Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        /// Complex tasks may be split, simple ones stay with one agent.
        case auto
        case single
        case team
    }

    public static let defaultDepth = 2
    public static let defaultParallel = 2
    public static let range = 1...8

    public var mode: Mode
    public var depth: Int
    /// Subtasks of one parent that may be in progress together.
    public var parallel: Int

    public static func modeKey(_ project: String) -> String { "delegationMode:" + project }
    public static func depthKey(_ project: String) -> String { "delegationDepth:" + project }
    public static func parallelKey(_ project: String) -> String { "delegationParallel:" + project }

    public init(project: String, defaults: UserDefaults = .standard) {
        func limit(_ key: String, _ fallback: Int) -> Int {
            let value = defaults.object(forKey: key) as? Int ?? fallback
            return min(Self.range.upperBound, max(Self.range.lowerBound, value))
        }
        mode = defaults.string(forKey: Self.modeKey(project)).flatMap(Mode.init) ?? .auto
        depth = limit(Self.depthKey(project), Self.defaultDepth)
        parallel = limit(Self.parallelKey(project), Self.defaultParallel)
    }
}

/// Subtasks spend their parents' budgets: usage is booked on the task itself and on every
/// task above it, so splitting work never starts a fresh allowance.
public struct TaskBudgetTree: Sendable {
    private let parents: [String: String]

    public init(tasks: [ProjectTask]) {
        parents = tasks.reduce(into: [:]) { $0[$1.id] = $1.parentID }
    }

    public static func spendKey(_ project: String, _ id: String) -> String { "taskAPISpend:\(project):\(id)" }
    public static func limitKey(_ project: String, _ id: String) -> String { "taskBudget:\(project):\(id)" }

    /// The task, its parent and so on up; stops at a repeat in a damaged file.
    public func lineage(_ id: String) -> [String] {
        var ids: [String] = []
        var next: String? = id
        while let current = next, !ids.contains(current) {
            ids.append(current)
            next = parents[current]
        }
        return ids
    }

    /// Charges of single tasks, summed over each task and everything above it.
    public func inclusive(_ charges: [String: Double]) -> [String: Double] {
        charges.reduce(into: [:]) { result, charge in
            for id in lineage(charge.key) { result[id, default: 0] += charge.value }
        }
    }

    /// Whether neither the task nor any task above it has used up its API budget.
    public func hasCapacity(_ id: String, project: String, defaults: UserDefaults = .standard) -> Bool {
        lineage(id).allSatisfy {
            let limit = defaults.double(forKey: Self.limitKey(project, $0))
            return limit <= 0 || defaults.double(forKey: Self.spendKey(project, $0)) < limit
        }
    }
}
