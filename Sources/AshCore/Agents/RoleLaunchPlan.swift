import Foundation

/// A model together with the command line program that runs it.
public struct ModelRoute: Equatable, Hashable, Sendable {
    /// `claude`, `codex`, `gemini` or `agy`.
    public let executable: String
    public let model: String

    public init(executable: String, model: String) {
        self.executable = executable
        self.model = model
    }

    /// Reads "sonnet", "gpt-5", "gemini-2.5-pro" or an explicit "codex:gpt-5".
    /// Returns nil for an empty or unrecognised name: the launcher never guesses a provider.
    public static func parse(_ value: String, provider: String? = nil) -> ModelRoute? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let colon = text.firstIndex(of: ":") {
            let head = text[..<colon].lowercased()
            let tail = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if known.contains(head), !tail.isEmpty { return ModelRoute(executable: head, model: tail) }
        }
        let lower = text.lowercased()
        if ["haiku", "sonnet", "opus"].contains(where: { lower.hasPrefix($0) }) || lower.hasPrefix("claude") {
            return ModelRoute(executable: "claude", model: text)
        }
        if lower.hasPrefix("gpt") || lower.hasPrefix("codex") || lower.range(of: #"^o\d"#, options: .regularExpression) != nil {
            return ModelRoute(executable: "codex", model: text)
        }
        if lower.hasPrefix("gemini") { return ModelRoute(executable: "gemini", model: text) }
        // A name that says nothing about its maker goes to the role's provider, if it has one.
        if let provider = provider?.lowercased(), known.contains(provider) {
            return ModelRoute(executable: provider, model: text)
        }
        return nil
    }

    /// The program behind a role's `preferredProvider` (an agent family: claude, openAI, google).
    /// Local models and unknown families have no single program, so they give nil.
    public static func executable(forFamily family: String?) -> String? {
        switch family {
        case "claude": "claude"
        case "openAI": "codex"
        case "google": "gemini"
        default: nil
        }
    }

    static let known: Set<String> = ["claude", "codex", "gemini", "agy"]
}

/// The outcome of choosing a model for one launch.
public struct ModelSelection: Equatable, Sendable {
    public let route: ModelRoute
    /// True when the preferred model was not usable and a fallback was taken instead.
    public let isFallback: Bool
    /// Candidates passed over, preferred first, so the UI can say why.
    public let skipped: [ModelRoute]
}

public enum ModelSelector {
    /// The first usable model of the role's preference list.
    ///
    /// - Parameters:
    ///   - preferred: the role's preferred model, then `fallbacks` in order.
    ///   - isAvailable: whether the program for a route is installed and signed in.
    ///   - unavailable: models known to be out right now (limits reached, errors).
    /// - Returns: nil when the role has no model preference or nothing on the list works:
    ///   the caller then keeps the preset's own model. Unavailable integrations are never imitated.
    public static func select(role: AgentRole, isAvailable: (ModelRoute) -> Bool,
                              unavailable: Set<ModelRoute> = []) -> ModelSelection? {
        select(preferred: role.suggestedModel, provider: ModelRoute.executable(forFamily: role.preferredProvider),
               fallbacks: role.fallbackModels, isAvailable: isAvailable, unavailable: unavailable)
    }

    public static func select(preferred: String?, provider: String? = nil, fallbacks: [String],
                              isAvailable: (ModelRoute) -> Bool,
                              unavailable: Set<ModelRoute> = []) -> ModelSelection? {
        var routes: [ModelRoute] = []
        if let preferred, let route = ModelRoute.parse(preferred, provider: provider) { routes.append(route) }
        for name in fallbacks {
            if let route = ModelRoute.parse(name, provider: provider), !routes.contains(route) { routes.append(route) }
        }
        var skipped: [ModelRoute] = []
        for (index, route) in routes.enumerated() {
            if unavailable.contains(route) || !isAvailable(route) {
                skipped.append(route)
                continue
            }
            return ModelSelection(route: route, isFallback: index > 0, skipped: skipped)
        }
        return nil
    }
}

extension RoleExecutionMode {
    /// Scouts and reviewers never change files.
    public var isReadOnly: Bool { self != .write }

    /// Claude Code tools closed for this mode.
    public var disallowedClaudeTools: [String] {
        isReadOnly ? ["Edit", "Write", "MultiEdit", "NotebookEdit"] : []
    }

    /// The part of the instructions that states the limit, since not every program can enforce it.
    public var rule: String? {
        switch self {
        case .write: nil
        case .readOnly: "Execution mode: read-only. Do not create, edit or delete files and do not run commands that change the repository or system. Report findings by mail."
        case .review: "Execution mode: review. Read code and run read-only checks only; do not change files. Send notes to the author by mail."
        }
    }
}

/// Instruction text for one launch, built from only what this agent needs.
public struct LaunchContext: Equatable, Sendable {
    public let text: String
    public let coreTokens: Int
    public let roleTokens: Int
    public let taskTokens: Int
    public let skillTokens: Int
    public var totalTokens: Int { coreTokens + roleTokens + taskTokens + skillTokens }
}

public enum LaunchContextBuilder {
    /// A rough count: four characters to a token. It is an estimate, never a provider figure.
    public static func estimateTokens(_ text: String) -> Int {
        text.isEmpty ? 0 : (text.utf8.count + 3) / 4
    }

    /// Core instructions + role instructions + task context + skills, in that order.
    /// - Parameters:
    ///   - core: the mandatory rules (room protocol, safety, global wishes); always included whole.
    ///   - role: this role's instructions only, never other roles'.
    ///   - mode: adds the read-only rule when the role may not write.
    ///   - task: the brief for the task at hand, if there is one.
    ///   - skills: names and bodies of skills this role needs.
    public static func build(core: String, role: String, mode: RoleExecutionMode = .write,
                             task: String? = nil, skills: [(name: String, body: String)] = []) -> LaunchContext {
        func clean(_ value: String?) -> String { value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let coreText = clean(core)
        let roleText = [clean(role), mode.rule].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        let taskText = clean(task)
        let skillText = skills
            .filter { !clean($0.body).isEmpty }
            .map { "### Skill: \($0.name)\n" + clean($0.body) }
            .joined(separator: "\n\n")
        let sections = [coreText, roleText, taskText.isEmpty ? "" : "## Task\n" + taskText, skillText]
        return LaunchContext(
            text: sections.filter { !$0.isEmpty }.joined(separator: "\n\n"),
            coreTokens: estimateTokens(coreText),
            roleTokens: estimateTokens(roleText),
            taskTokens: estimateTokens(taskText),
            skillTokens: estimateTokens(skillText))
    }

    /// Share of the full regulation saved by sending `context` instead (0…1), an estimate.
    public static func savings(full: String, context: LaunchContext) -> Double {
        let baseline = estimateTokens(full)
        guard baseline > 0 else { return 0 }
        return max(0, 1 - Double(context.totalTokens) / Double(baseline))
    }
}
