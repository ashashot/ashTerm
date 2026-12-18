import Foundation

/// What a notification is about; each has its own switch in the settings.
public enum NotificationCategory: CaseIterable, Sendable {
    case taskCompleted
    case taskStatusChanged
    case agentFinished
    case attention
    case critical
    case resources
}

/// The user's notification switches. The master switch wins over every category.
public struct NotificationSettings: Sendable, Equatable {
    public var isEnabled: Bool
    public var categories: Set<NotificationCategory>

    public init(isEnabled: Bool, categories: Set<NotificationCategory>) {
        self.isEnabled = isEnabled
        self.categories = categories
    }

    public func allows(_ category: NotificationCategory) -> Bool {
        isEnabled && categories.contains(category)
    }
}

/// Compares task statuses with the last successful read of a project.
public struct TaskTransitions: Sendable {
    public struct Change: Sendable {
        public let task: ProjectTask
        /// Nil when the task appeared after the baseline was recorded.
        public let previousStatus: ProjectTask.Status?

        /// What to announce the change as; nil for a new task that still waits for its turn.
        public var category: NotificationCategory? {
            switch task.status {
            case .done: .taskCompleted
            case .blocked: .critical
            case .todo, .inProgress: previousStatus == nil ? nil : .taskStatusChanged
            }
        }
    }

    private var known: [String: ProjectTask.Status]?

    public init() {}

    public var hasBaseline: Bool { known != nil }

    /// Tasks that have just become done or blocked, including newly created tasks.
    public mutating func update(_ tasks: [ProjectTask]) -> [ProjectTask] {
        updateChanges(tasks).filter { $0.category == .taskCompleted || $0.category == .critical }.map(\.task)
    }

    /// The first call only records a baseline. Later calls include creations and status changes.
    public mutating func updateChanges(_ tasks: [ProjectTask]) -> [Change] {
        let previous = known
        known = Dictionary(tasks.map { ($0.id, $0.status) }, uniquingKeysWith: { _, last in last })
        guard let previous else { return [] }
        return tasks.compactMap { task in
            let old = previous[task.id]
            guard old != task.status else { return nil }
            return Change(task: task, previousStatus: old)
        }
    }
}

/// Which sessions the user has already been told are waiting.
public struct AttentionLedger: Sendable {
    /// A menu being redrawn may vanish from the screen for a moment; that is not a new question.
    public static let grace: TimeInterval = 5
    /// An answered menu stays on the screen for a moment until the program redraws it.
    public static let redraw: TimeInterval = 2
    private var lastSeen: [String: Date] = [:]
    private var answered: [String: Date] = [:]

    public init() {}

    /// True only when the session was not already waiting.
    public mutating func announce(_ id: String, at date: Date) -> Bool {
        if let time = answered[id] {
            guard date.timeIntervalSince(time) >= Self.redraw else { return false }
            answered[id] = nil
        }
        return lastSeen.updateValue(date, forKey: id) == nil
    }

    /// The user answered: whatever the session asks next is a new request.
    public mutating func answer(_ id: String, at date: Date) {
        lastSeen[id] = nil
        answered[id] = date
    }

    /// Keeps the sessions that still wait and forgets those gone for longer than the grace period.
    public mutating func keep(_ waiting: Set<String>, at date: Date) {
        for id in waiting where lastSeen[id] != nil { lastSeen[id] = date }
        lastSeen = lastSeen.filter { date.timeIntervalSince($0.value) <= Self.grace }
    }
}

/// Warns once when a usage window passes the threshold, and again after it has reset.
public struct UsageAlerts: Sendable {
    public static let thresholds = 75...100

    /// The windows already warned about, with the reset time known at that moment.
    private var warned: [String: Date?] = [:]

    public init() {}

    public mutating func shouldWarn(_ key: String, usedPercent: Double, resetsAt: Date?,
                                    threshold: Int, at now: Date) -> Bool {
        // Also refuses NaN and infinity.
        guard (0.0...100.0).contains(usedPercent) else { return false }
        // A reading from before the reset says nothing about the current window.
        if let resetsAt, resetsAt <= now { return false }
        if let stored = warned[key], let reset = stored, reset <= now { warned[key] = nil }
        let threshold = min(max(threshold, Self.thresholds.lowerBound), Self.thresholds.upperBound)
        guard usedPercent >= Double(threshold) else {
            warned[key] = nil
            return false
        }
        guard warned[key] == nil else { return false }
        warned.updateValue(resetsAt, forKey: key)
        return true
    }
}

/// Tells an agent that crashed from one the user closed.
public enum AgentFailure {
    private static let agents: Set<String> = ["claude", "codex", "gemini", "agy"]
    /// SIGHUP, SIGINT and SIGTERM: the user or ashTerm asked the program to stop.
    private static let stopped: Set<Int> = [129, 130, 143]

    /// Whether a shell command line starts a coding agent, e.g. `cd app && FOO=1 claude`.
    public static func startsAgent(_ command: String) -> Bool {
        command.split(whereSeparator: { "&;|\n".contains($0) }).contains { part in
            let program = part.split(separator: " ").first { !$0.contains("=") }
            guard let program else { return false }
            let name = program.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            return agents.contains(URL(fileURLWithPath: name).lastPathComponent)
        }
    }

    public static func isCrash(exitCode: Int?) -> Bool {
        guard let exitCode, exitCode != 0 else { return false }
        return !stopped.contains(exitCode)
    }
}
