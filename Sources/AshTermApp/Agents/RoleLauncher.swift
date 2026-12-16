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
    private static let mailCommands = ["msg", "team", "inbox", "vote", "status"]

    /// What a room agent needs on its command line so it can use the mail.
    static func roomArguments(for preset: AgentPreset) throws -> String {
        switch preset.executable {
        case "codex":
            // Keep mail tied to this session, without imposing the workspace profile on Full Access.
            preset.usesCodexFullAccess ? "--no-daemon" : codexArguments
        case "gemini": try geminiArguments()
        case "agy": antigravityArguments
        default: claudeArguments
        }
    }

    /// Codex's sandbox blocks every socket. This profile is the workspace sandbox plus the app's
    /// socket only: the network proxy keeps the internet closed, as it is by default. The shared
    /// background server is off, or commands would not run in this session and mail would not
    /// know who writes.
    private static var codexArguments: String {
        let settings = [
            "default_permissions=\"ashterm\"",
            "permissions.ashterm.extends=\":workspace\"",
            "permissions.ashterm.network.enabled=true",
            "permissions.ashterm.network.unix_sockets={\"\(ControlSocket.path)\"=\"allow\"}",
            "features.network_proxy=true",
        ]
        return (["--no-daemon"] + settings.map { "-c " + Shell.quote($0) }).joined(separator: " ")
    }

    private static func geminiArguments() throws -> String {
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
        return "--policy " + Shell.quote(url.path)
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
    private static var claudeArguments: String {
        let allowed = mailCommands.map { "Bash(ashterm \($0):*)" }.joined(separator: ",")
        // `=` keeps these list options from swallowing the first prompt that follows.
        return "--allowedTools=\(Shell.quote(allowed)) --disallowedTools=SendMessage,ListAgents"
    }

    /// Writes the instructions and returns them for `AgentPreset.command(prompt:model:instructions:)`.
    @discardableResult
    static func prepare(project: String, role: AgentRole, agentName: String, roomName: String) throws -> AgentInstructions.Content {
        var parts = [role.instructions,
                     RoomStore.protocolText(projectDirectory: project, agentName: agentName, roleTitle: role.title, roomName: roomName)]
        let global = AgentInstructions.text
        if !global.isEmpty { parts.append(global) }
        let text = parts.joined(separator: "\n\n")
        let url = instructionsFileURL(project: project, agentName: agentName)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return AgentInstructions.Content(text: text, fileURL: url)
    }
}