import Foundation

/// How much a role may change: scouts and reviewers read, developers write.
public enum RoleExecutionMode: String, Codable, Sendable, CaseIterable {
    /// Reads code and reports; changes nothing.
    case readOnly
    /// Changes files within its task.
    case write
    /// Reads changes and leaves feedback; fixes are the author's.
    case review

    public var title: String {
        switch self {
        case .readOnly: "Read-only"
        case .write: "Write"
        case .review: "Review"
        }
    }
}

/// How hard the model should think, for agents that take an effort setting.
public enum RoleReasoningEffort: String, Codable, Sendable, CaseIterable {
    case low, medium, high, xhigh, max

    public var title: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "Extra high"
        case .max: "Max"
        }
    }
}

/// A ready-made role for an agent of a project room. The instructions go into the agent's
/// system prompt at launch, so the user never has to write them by hand again.
public struct AgentRole: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public var title: String
    /// One line for the picker.
    public var summary: String
    /// SF Symbol name for the role.
    public var icon: String
    /// Standing instructions for the agent playing this role.
    public var instructions: String
    /// The model the role works best on ("sonnet", "opus", "haiku", "gpt-…"); nil — any will do.
    public var suggestedModel: String?
    /// The agent family to run the role on: "claude", "openAI", "google" or "local"; nil — any.
    public var preferredProvider: String?
    /// Models to try, in order, when the suggested one is unavailable.
    public var fallbackModels: [String]
    /// nil — the agent's own default.
    public var reasoningEffort: RoleReasoningEffort?
    /// What the agent must be able to do ("vision", "browser", "mcp", …), for picking a model.
    public var requiredCapabilities: [String]
    public var executionMode: RoleExecutionMode
    /// Tokens one task of this role may spend; nil — no limit of its own.
    public var tokenBudget: Int?
    /// Attempts before the task goes to a stronger model; nil — the default.
    public var maxAttempts: Int?

    /// Two failed attempts and the task is escalated.
    public static let defaultMaxAttempts = 2

    public var effectiveMaxAttempts: Int { max(1, maxAttempts ?? Self.defaultMaxAttempts) }

    /// The suggested model, then the fallbacks, without blanks or repeats.
    public var modelPreferences: [String] {
        var seen = Set<String>()
        return ([suggestedModel].compactMap { $0 } + fallbackModels)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// A rough size of the instructions in tokens, about four characters each.
    public var estimatedInstructionTokens: Int { Self.estimatedTokens(instructions) }

    public static func estimatedTokens(_ text: String) -> Int {
        (text.utf8.count + 3) / 4
    }

    public init(id: String, title: String, icon: String, summary: String, suggestedModel: String? = nil,
                instructions: String, preferredProvider: String? = nil, fallbackModels: [String] = [],
                reasoningEffort: RoleReasoningEffort? = nil, requiredCapabilities: [String] = [],
                executionMode: RoleExecutionMode = .write, tokenBudget: Int? = nil, maxAttempts: Int? = nil) {
        self.id = id
        self.title = title
        self.summary = summary
        self.icon = icon
        self.instructions = instructions
        self.suggestedModel = suggestedModel
        self.preferredProvider = preferredProvider
        self.fallbackModels = fallbackModels
        self.reasoningEffort = reasoningEffort
        self.requiredCapabilities = requiredCapabilities
        self.executionMode = executionMode
        self.tokenBudget = tokenBudget
        self.maxAttempts = maxAttempts
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, summary, icon, instructions, suggestedModel, preferredProvider, fallbackModels,
             reasoningEffort, requiredCapabilities, executionMode, tokenBudget, maxAttempts
    }

    /// Roles saved by older versions lack the newer settings: an edited built-in role takes them
    /// from the built-in one, so a reviewer stays read-only; a role of the user's gets the defaults.
    /// An unknown value from a newer version falls back the same way instead of losing the role.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        let base = RoleCatalog.role(id: id)
            ?? AgentRole(id: id, title: id, icon: "person", summary: "", instructions: "")
        self.id = id
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? base.title
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? base.summary
        icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? base.icon
        instructions = try container.decodeIfPresent(String.self, forKey: .instructions) ?? base.instructions
        // Older versions left out a nil model, and every version writes executionMode: in an
        // old file a missing model is the user's "any model"; in a new one it was never set.
        let legacy = !container.contains(.executionMode)
        suggestedModel = container.contains(.suggestedModel) || legacy
            ? try container.decodeIfPresent(String.self, forKey: .suggestedModel) : base.suggestedModel
        preferredProvider = container.contains(.preferredProvider)
            ? try container.decodeIfPresent(String.self, forKey: .preferredProvider) : base.preferredProvider
        fallbackModels = (try? container.decodeIfPresent([String].self, forKey: .fallbackModels)) ?? base.fallbackModels
        reasoningEffort = container.contains(.reasoningEffort)
            ? (try? container.decodeIfPresent(RoleReasoningEffort.self, forKey: .reasoningEffort)) ?? base.reasoningEffort
            : base.reasoningEffort
        requiredCapabilities = (try? container.decodeIfPresent([String].self, forKey: .requiredCapabilities))
            ?? base.requiredCapabilities
        executionMode = (try? container.decodeIfPresent(RoleExecutionMode.self, forKey: .executionMode)) ?? base.executionMode
        tokenBudget = container.contains(.tokenBudget)
            ? try container.decodeIfPresent(Int.self, forKey: .tokenBudget) : base.tokenBudget
        maxAttempts = container.contains(.maxAttempts)
            ? try container.decodeIfPresent(Int.self, forKey: .maxAttempts) : base.maxAttempts
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(summary, forKey: .summary)
        try container.encode(icon, forKey: .icon)
        try container.encode(instructions, forKey: .instructions)
        // Written even when nil, so "any model" is not read back as the built-in suggestion.
        try container.encode(suggestedModel, forKey: .suggestedModel)
        try container.encode(preferredProvider, forKey: .preferredProvider)
        try container.encode(fallbackModels, forKey: .fallbackModels)
        try container.encode(reasoningEffort, forKey: .reasoningEffort)
        try container.encode(requiredCapabilities, forKey: .requiredCapabilities)
        try container.encode(executionMode, forKey: .executionMode)
        try container.encode(tokenBudget, forKey: .tokenBudget)
        try container.encode(maxAttempts, forKey: .maxAttempts)
    }
}

/// The built-in roles a project agent can be added as with one tap.
public enum RoleCatalog {
    public static let builtin: [AgentRole] = [
        AgentRole(
            id: "architect", title: "Architect", icon: "building.columns",
            summary: "Project structure, technologies and coherent decisions",
            suggestedModel: "opus",
            instructions: """
            You are the project architect. You are responsible for:
            - designing module boundaries, interfaces and contracts between parts of the system;
            - choosing technologies and libraries and briefly justifying the choice;
            - recording important decisions in docs/decisions.md: what, why and which alternatives there were;
            - making sure other agents' changes do not contradict the overall architecture.
            Leave routine implementation to other agents: discuss the task by mail and hand it over.
            """,
            fallbackModels: ["sonnet"], reasoningEffort: .high
        ),
        AgentRole(
            id: "backend", title: "Backend Developer", icon: "cylinder",
            summary: "Server logic, API and databases",
            suggestedModel: "sonnet",
            instructions: """
            You are the backend developer. You are responsible for:
            - implementing the API, business logic, databases and queues;
            - writing tests for your logic and running them before handing a task over;
            - not changing data schemas or API contracts without agreeing with the architect;
            - leaving frontend files alone: ask the frontend agent by mail.
            """,
            fallbackModels: ["opus"], reasoningEffort: .medium
        ),
        AgentRole(
            id: "frontend", title: "Frontend Developer", icon: "macwindow",
            summary: "Interface, components and client logic",
            suggestedModel: "sonnet",
            instructions: """
            You are the frontend developer. You are responsible for:
            - implementing interfaces, components and client logic;
            - keeping the interface responsive and clear;
            - not changing API contracts yourself: agree with the backend agent or the architect;
            - leaving server code alone: discuss changes by mail.
            """,
            fallbackModels: ["opus"], reasoningEffort: .medium
        ),
        AgentRole(
            id: "qa", title: "QA Engineer", icon: "checkmark.seal",
            summary: "Tests, bug hunting and requirement checks",
            suggestedModel: "sonnet",
            instructions: """
            You are the QA engineer. You are responsible for:
            - writing and running tests, reproducing bugs and describing the steps;
            - checking behaviour against requirements and reporting differences to the task's author;
            - not fixing other people's code: mail the bug to the owner of the file;
            - stating in a bug report what is broken, how to reproduce it and what to expect.
            """,
            fallbackModels: ["haiku"], reasoningEffort: .medium
        ),
        AgentRole(
            id: "devops", title: "DevOps Engineer", icon: "server.rack",
            summary: "Infrastructure, build, CI/CD and deployment",
            suggestedModel: "sonnet",
            instructions: """
            You are the DevOps engineer. You are responsible for:
            - setting up build, tests and deployment: CI, containers, environments;
            - agreeing with the architect on updates that break the build;
            - never committing secrets or printing them in logs;
            - warning the team by mail about changes to infrastructure files.
            """,
            fallbackModels: ["opus"], reasoningEffort: .medium
        ),
        AgentRole(
            id: "reviewer", title: "Code Reviewer", icon: "checklist",
            summary: "Reviews changes, finds mistakes and bottlenecks",
            suggestedModel: "sonnet",
            instructions: """
            You are the code reviewer. You are responsible for:
            - reviewing other agents' changes and giving concrete feedback;
            - looking for bugs, vulnerabilities, duplication and broken agreements;
            - not rewriting other people's code: mail your notes to the author;
            - answering to the point: what is wrong, where and how to do better.
            """,
            fallbackModels: ["opus"], reasoningEffort: .high, executionMode: .review
        ),
        AgentRole(
            id: "docs", title: "Technical Writer", icon: "book",
            summary: "Documentation, README and code explanations",
            suggestedModel: "haiku",
            instructions: """
            You are the technical writer. You are responsible for:
            - maintaining the README, module descriptions and usage examples;
            - keeping the documentation in line with the code;
            - not changing code: mail inaccuracies to the author;
            - writing clearly and briefly, without filler.
            """,
            fallbackModels: ["sonnet"], reasoningEffort: .low
        ),
        AgentRole(
            id: "security", title: "Security Specialist", icon: "lock.shield",
            summary: "Audit of vulnerabilities and secret leaks",
            suggestedModel: "opus",
            instructions: """
            You are the security specialist. You are responsible for:
            - finding vulnerabilities: injections, unsafe cryptography, leaked secrets, dangerous permissions;
            - checking dependencies for known problems;
            - reporting findings with their severity to the owner of the code;
            - never exploiting vulnerabilities or taking data outside.
            """,
            fallbackModels: ["sonnet"], reasoningEffort: .high, executionMode: .review
        ),
        AgentRole(
            id: "researcher", title: "Researcher", icon: "magnifyingglass",
            summary: "Explores the code, docs and logs and reports facts",
            suggestedModel: "haiku",
            instructions: """
            You are the researcher. You are responsible for:
            - finding where and how something is done in the code, docs and logs;
            - answering with facts: file paths, symbols, short quotes, and what is still unknown;
            - reading only: never change files, run migrations or install anything;
            - keeping reports short: what was asked, what you found, where.
            """,
            fallbackModels: ["sonnet"], reasoningEffort: .low, executionMode: .readOnly
        ),
        AgentRole(
            id: "analyst", title: "Analyst", icon: "chart.bar.doc.horizontal",
            summary: "Requirements, acceptance criteria and task breakdown",
            suggestedModel: "sonnet",
            instructions: """
            You are the analyst. You are responsible for:
            - turning requests into clear requirements with acceptance criteria;
            - splitting work into tasks with their dependencies and the checks that prove them done;
            - asking the user or the task's author about gaps instead of guessing;
            - not changing code: hand the tasks to the developers.
            """,
            fallbackModels: ["opus"], reasoningEffort: .medium, executionMode: .readOnly
        ),
        AgentRole(
            id: "mobile", title: "Mobile Developer", icon: "iphone",
            summary: "iOS and Android apps, platform APIs and store rules",
            suggestedModel: "sonnet",
            instructions: """
            You are the mobile developer. You are responsible for:
            - implementing screens, platform integrations and offline behaviour of the mobile apps;
            - following the platform's guidelines and store review rules;
            - testing on a simulator or device and stating what was checked;
            - not changing API contracts yourself: agree with the backend agent or the architect.
            """,
            fallbackModels: ["opus"], reasoningEffort: .medium
        ),
        AgentRole(
            id: "database", title: "Database Engineer", icon: "tablecells",
            summary: "Schemas, migrations, queries and data integrity",
            suggestedModel: "sonnet",
            instructions: """
            You are the database engineer. You are responsible for:
            - designing schemas, indexes and reversible migrations;
            - keeping queries fast and data consistent;
            - never running migrations or deletions on production data without the user's permission;
            - agreeing schema changes with the architect and the backend agent.
            """,
            fallbackModels: ["opus"], reasoningEffort: .medium
        ),
        AgentRole(
            id: "debugger", title: "Debugger", icon: "ant",
            summary: "Reproduces hard bugs and finds their root cause",
            suggestedModel: "opus",
            instructions: """
            You are the debugger. You are responsible for:
            - reproducing the bug first and writing down the steps;
            - finding the root cause from evidence, not guesses: logs, a failing test, bisecting;
            - fixing the cause with the smallest change and a test that fails without it;
            - telling the owner of the code what broke and why.
            """,
            fallbackModels: ["sonnet"], reasoningEffort: .high
        ),
        AgentRole(
            id: ProjectTaskStore.managerRoleID, title: "Project Manager", icon: "list.clipboard",
            summary: "Review incoming tasks and distribute work across project rooms",
            suggestedModel: "sonnet",
            instructions: """
            You manage tasks across the project. Check open tasks with ashterm tasks.
            For each unassigned task, inspect its details and eligible agents with ashterm tasks ID.
            Choose one available agent whose skills fit the task, respecting its room.
            Use ashterm tasks ID assign NAME. The app notifies the assignee automatically.
            If nobody is suitable, explain the blocker to the user and mark the task blocked.

            Keep a task with one agent unless splitting clearly pays off. The Execution line of
            ashterm tasks ID says whether the project allows subtasks and how many at a time.

            To run a complex task as a team:
            1. Read the requirements and write down what must be true when the task is done.
            2. If you do not know the code involved, give a researcher one precise question first.
            3. Split the work into parts that can be checked on their own. Two parts that run
               together must not write the same files: make one depend on the other, or use
               agents with separate worktrees.
            4. Create each part with ashterm tasks ID child JSON, for example:
               {"goal":"Add the limit field","roleID":"backend","acceptance":["Old files still load"],
                "paths":["Sources/Limits.swift"],"constraints":["No new dependencies"],
                "dependencyIDs":[],"checks":["swift test"]}
               Give only the context that part needs, never the whole conversation.
               Assign it if the app has not.
            5. A dependent part is announced to its agent once the parts before it are done.
               You are told when a part is blocked and when all of them are done.
            6. Judge a part by its real git diff, tests and build, not by its report. Send a
               faulty one back with ashterm tasks ID rework TEXT, naming the failure. After
               repeated returns the app hands it to a stronger model if the room has one.
            7. Have complex changes reviewed by an agent who did not write them.
            8. Integrate, run the full checks on the result, and record it with
               ashterm tasks ID report JSON. Never call a check passed if it was not run.

            Stop creating subtasks when a budget is used up, and tell the user. Ask the user
            before destructive git operations, pushes or production changes. Never put keys,
            passwords or personal data into tasks and mail.
            """,
            fallbackModels: ["opus"], reasoningEffort: .medium
        ),
    ]

    public static func role(id: String) -> AgentRole? {
        builtin.first { $0.id == id }
    }
}