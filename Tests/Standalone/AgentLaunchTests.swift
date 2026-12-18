// Stand-ins for app state that isn't needed to build a Codex command.
import AshCore
import CryptoKit
import Foundation
enum TerminalSession { static let cliDirectory: String? = nil }
enum Preferences {
    static let agentInstructions = "AgentLaunchTestInstructions"
    static let localModelName = "AgentLaunchTestModel"
    static let localModelServer = "AgentLaunchTestServer"
    static let useBuiltinUzuServer = "AgentLaunchTestBuiltinServer"
}
enum HistoryRecorder { static let supportDirectory = FileManager.default.temporaryDirectory }

private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: [String]] = [:]

    override func stringArray(forKey defaultName: String) -> [String]? { values[defaultName] }

    override func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value as? [String]
    }
}

@main
enum AgentLaunchTests {
    static func main() throws {
        let defaults = MemoryDefaults()
        let project = FileManager.default.currentDirectoryPath
        let approval = RoomAgentFullAccess(agentID: "agent", project: project, directory: project)
        precondition(!approval.isApproved(in: defaults))
        approval.approve(in: defaults)
        let relaunched = RoomAgentFullAccess(agentID: "agent", project: project, directory: project + "/.")
        precondition(relaunched.isApproved(in: defaults))
        let otherDirectory = RoomAgentFullAccess(agentID: "agent", project: project, directory: project + "/other")
        precondition(!otherDirectory.isApproved(in: defaults))
        let otherProject = RoomAgentFullAccess(agentID: "agent", project: project + "/other", directory: project)
        precondition(!otherProject.isApproved(in: defaults))
        let otherAgent = RoomAgentFullAccess(agentID: "other", project: project, directory: project)
        precondition(!otherAgent.isApproved(in: defaults))

        let flag = "--dangerously-bypass-approvals-and-sandbox"
        let full = AgentCatalog.preset(id: "codex-full-access")!
        precondition(AgentCatalog.defaultPreset != full)
        precondition(AgentCatalog.presets(in: .openAI, startingWithPrompt: true).contains(full))
        precondition(full.fullAccessWarning != nil)
        precondition(full.command(prompt: nil) == "codex " + flag)
        precondition(AgentCatalog.localFallback(for: full.id)?.id == "codex-local")
        precondition(AgentCatalog.cloudCounterpart(of: "codex-local")?.id == "codex")
        precondition(AgentCatalog.cloudCounterpart(of: "claude-local")?.id == "claude")
        precondition(AgentCatalog.cloudCounterpart(of: "codex") == nil)
        // A started Codex agent stays Codex, whatever model its role suggests, and never runs locally.
        let codexOnly = AgentCatalog.preset(id: "codex")!
        let stays = RoleLauncher.resolve(preset: codexOnly, model: "", role: RoleCatalog.role(id: "qa")!,
                                        isInstalled: { $0 == codexOnly.executable })
        precondition(stays.preset.id == "codex" && !stays.preset.command(prompt: nil, model: stays.model).contains("--oss"))

        let args = try RoleLauncher.roomArguments(for: full)
        precondition(args == "--no-daemon")
        let role = AgentInstructions.Content(text: "Role", fileURL: URL(fileURLWithPath: "/tmp/test role"))
        let command = full.command(prompt: "fix it", model: "test", instructions: role, arguments: args)
        precondition(command.hasPrefix("codex --no-daemon -c \"developer_instructions="))
        precondition(command.hasSuffix(flag + " --model 'test' 'fix it'"))

        for id in ["codex", "codex-local", "codex-resume"] {
            let preset = AgentCatalog.preset(id: id)!
            let arguments = try RoleLauncher.roomArguments(for: preset)
            precondition(arguments.contains("default_permissions"))
            precondition(preset.fullAccessWarning == nil)
            precondition(!preset.command(prompt: nil, arguments: arguments).contains(flag))
        }

        var reviewer = RoleCatalog.builtin[0]
        reviewer.executionMode = .readOnly
        reviewer.reasoningEffort = .high
        let claude = AgentCatalog.preset(id: "claude")!
        let closed = try RoleLauncher.roomArguments(for: claude, role: reviewer)
        precondition(closed.contains("Edit,Write,MultiEdit,NotebookEdit") && closed.contains("--effort high"))
        var writer = RoleCatalog.builtin[0]
        writer.executionMode = .write
        writer.reasoningEffort = nil
        let plain = try RoleLauncher.roomArguments(for: claude, role: writer)
        let bare = try RoleLauncher.roomArguments(for: claude)
        precondition(plain == bare)
        let codexClosed = try RoleLauncher.roomArguments(for: AgentCatalog.preset(id: "codex")!, role: reviewer)
        precondition(codexClosed.contains(":read-only"))

        reviewer.suggestedModel = "gpt-5"
        reviewer.fallbackModels = ["haiku"]
        let moved = RoleLauncher.resolve(preset: claude, model: "", role: reviewer, isInstalled: { $0 == "claude" })
        precondition(moved.model == "haiku" && moved.selection?.isFallback == true)
        let kept = RoleLauncher.resolve(preset: claude, model: "opus", role: reviewer, isInstalled: { _ in true })
        precondition(kept.model == "opus" && kept.selection == nil)
        let codex = RoleLauncher.resolve(preset: claude, model: "", role: reviewer, isInstalled: { _ in true })
        precondition(codex.preset.id == "codex" && codex.model == "gpt-5")
    }
}
