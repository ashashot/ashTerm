import AshCore
import CryptoKit
import Foundation

/// The instructions file for a room agent and what gets passed to the launch command.
/// The role, the room protocol and the global wishes travel as one file, appended to the
/// system prompt with `--append-system-prompt`, so the user never writes them again.
enum RoleLauncher {
    static var instructionsDirectory: URL {
        HistoryRecorder.supportDirectory.appendingPathComponent("role-instructions")
    }

    /// One file per project and agent: stable across launches, distinct between projects.
    static func instructionsFileURL(project: String, agentName: String) -> URL {
        let digest = SHA256.hash(data: Data(project.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined().prefix(10)
        return instructionsDirectory.appendingPathComponent("\(hash)-\(agentName).md")
    }

    /// The mail commands room agents may run without asking.
    private static let mailCommands = ["msg", "team", "inbox", "vote", "status", "memory", "launch"]

    /// What a room agent needs on its command line so it can use the mail.
    /// - Parameter role: when given, its execution mode and reasoning effort are enforced
    ///   with the program's own flags wherever the program has them.
    static func roomArguments(for preset: AgentPreset, role: AgentRole? = nil) throws -> String {
        let base: String
        switch preset.executable {
        case "codex":
            // Keep mail tied to this session, without imposing the workspace profile on Full Access.
            base = preset.usesCodexFullAccess ? "--no-daemon" : codexArguments(readOnly: role?.executionMode.isReadOnly == true)
        case "gemini": base = try geminiArguments(readOnly: role?.executionMode.isReadOnly == true)
        case "agy": base = antigravityArguments
        default: base = claudeArguments(closing: role?.executionMode.disallowedClaudeTools ?? [])
        }
        return ([base] + effortArguments(for: preset.executable, effort: role?.reasoningEffort))
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Reasoning effort as the program takes it; programs without the setting get nothing.
    private static func effortArguments(for executable: String, effort: RoleReasoningEffort?) -> [String] {
        guard let effort else { return [] }
        switch executable {
        case "claude": return ["--effort " + effort.rawValue]
        case "codex":
            let level = effort == .max ? "xhigh" : effort.rawValue
            return ["-c " + Shell.quote("model_reasoning_effort=\"\(level)\"")]
        default: return []
        }
    }

    /// The model and program a role launches on: the user's own choice always wins, and the role's
    /// preference (with its fallbacks) fills in only when no model was chosen.
    struct Resolved {
        var preset: AgentPreset
        var model: String
        /// Set when the role's list was used, so the UI can say a fallback was taken.
        var selection: ModelSelection?
    }

    /// The plain preset of each program, the only ones a role preference may switch between.
    private static let plainPresets = ["claude": "claude", "codex": "codex", "gemini": "gemini", "agy": "antigravity"]

    static func resolve(preset: AgentPreset, model: String, role: AgentRole,
                        unavailable: Set<ModelRoute> = [],
                        isInstalled: (String) -> Bool = AgentCatalog.isInstalled) -> Resolved {
        let own = Resolved(preset: preset, model: model, selection: nil)
        guard model.trimmingCharacters(in: .whitespaces).isEmpty, !preset.usesLocalModel,
              let selection = ModelSelector.select(role: role, isAvailable: { isInstalled($0.executable) },
                                                   unavailable: unavailable)
        else { return own }
        var target = preset
        if selection.route.executable != preset.executable {
            // Only a plain preset may move to another program; resume and full-access ones stay as chosen.
            guard plainPresets[preset.executable] == preset.id,
                  let id = plainPresets[selection.route.executable], let other = AgentCatalog.preset(id: id)
            else { return own }
            target = other
        }
        return Resolved(preset: target, model: selection.route.model, selection: selection)
    }

    /// Codex's sandbox blocks every socket. This profile is the workspace sandbox plus the app's
    /// socket only: the network proxy keeps the internet closed, as it is by default. The shared
    /// background server is off, or commands would not run in this session and mail would not
    /// know who writes.
    private static func codexArguments(readOnly: Bool) -> String {
        let settings = [
            "default_permissions=\"ashterm\"",
            "permissions.ashterm.extends=\"\(readOnly ? ":read-only" : ":workspace")\"",
            "permissions.ashterm.network.enabled=true",
            "permissions.ashterm.network.unix_sockets={\"\(ControlSocket.path)\"=\"allow\"}",
            "features.network_proxy=true",
        ]
        return (["--no-daemon"] + settings.map { "-c " + Shell.quote($0) }).joined(separator: " ")
    }

    private static func geminiArguments(readOnly: Bool) throws -> String {
        let url = instructionsDirectory.appendingPathComponent("gemini-mail-policy.toml")
        let prefixes = mailCommands.map { "\"ashterm \($0)\"" }.joined(separator: ", ")
        let policy = """
        [[rule]]
        toolName = "run_shell_command"
        commandPrefix = [\(prefixes)]
        decision = "allow"
        priority = 100

        """
        try FileManager.default.createDirectory(at: instructionsDirectory, withIntermediateDirectories: true)
        try policy.write(to: url, atomically: true, encoding: .utf8)
        return "--policy " + Shell.quote(url.path) + (readOnly ? " --approval-mode plan" : "")
    }

    /// Antigravity takes permission rules for one session as inline settings, never saved to disk.
    private static var antigravityArguments: String {
        let rules = mailCommands.map { "command(ashterm \($0))" }
        let settings = ["permissions": ["allow": rules]]
        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "" }
        return "--settings " + Shell.quote(String(decoding: data, as: UTF8.self))
    }

    /// Lets room agents use the mail without asking, and closes Claude Code's own session
    /// messaging, which would go around the room rules.
    private static func claudeArguments(closing tools: [String] = []) -> String {
        let allowed = mailCommands.map { "Bash(ashterm \($0):*)" }.joined(separator: ",")
        // `=` keeps these list options from swallowing the first prompt that follows.
        return "--allowedTools=\(Shell.quote(allowed)) --disallowedTools=" + (["SendMessage", "ListAgents"] + tools).joined(separator: ",")
    }

    /// Writes the instructions and returns them for `AgentPreset.command(prompt:model:instructions:)`.
    /// The context follows the launch scheme — core rules first, then this role's instructions and
    /// its execution mode — so an agent gets only what it needs. When `roles` are given, the token
    /// saving of this focused context against the full regulation (the room protocol, every role and
    /// the global wishes) is measured and logged, confirming the economy with a measurement.
    @discardableResult
    static func prepare(project: String, role: AgentRole, agentName: String, roomName: String,
                        workingDirectory: String? = nil, roles: [AgentRole] = []) throws -> AgentInstructions.Content {
        let protocolText = RoomStore.protocolText(projectDirectory: project, agentName: agentName,
                                                  roleTitle: role.title, roomName: roomName,
                                                  workingDirectory: workingDirectory)
        let core = [protocolText, AgentInstructions.text].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let context = LaunchContextBuilder.build(core: core, role: role.instructions, mode: role.executionMode)
        let text = context.text
        let url = instructionsFileURL(project: project, agentName: agentName)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if !roles.isEmpty {
            let regulation = ([protocolText] + roles.map(\.instructions) + [AgentInstructions.text])
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n\n")
            let saved = LaunchContextBuilder.savings(full: regulation, context: context)
            NSLog("ashTerm: %@ context is %d of %d regulation tokens, %.0f%% saved", agentName,
                  context.totalTokens, LaunchContextBuilder.estimateTokens(regulation), saved * 100)
        }
        return AgentInstructions.Content(text: text, fileURL: url)
    }
}