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

    /// Lets room agents use the mail without asking, and closes Claude Code's own session
    /// messaging, which would go around the room rules.
    static var roomArguments: String {
        let allowed = ["msg", "team", "inbox", "vote", "status"].map { "Bash(ashterm \($0):*)" }.joined(separator: ",")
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