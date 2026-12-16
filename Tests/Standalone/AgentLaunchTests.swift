// Stand-ins for app state that isn't needed to build a Codex command.
import CryptoKit
enum TerminalSession { static let cliDirectory: String? = nil }
enum Preferences { static let agentInstructions = "AgentLaunchTestInstructions" }
enum HistoryRecorder { static let supportDirectory = FileManager.default.temporaryDirectory }
enum LocalModels {
    static let model = "test"
    static let codexProvider = "ollama"
    static func environmentPrefix(model: String?) -> String { "" }
}

@main
enum AgentLaunchTests {
    static func main() throws {
        let flag = "--dangerously-bypass-approvals-and-sandbox"
        let full = AgentCatalog.preset(id: "codex-full-access")!
        precondition(AgentCatalog.defaultPreset != full)
        precondition(AgentCatalog.presets(in: .openAI, startingWithPrompt: true).contains(full))
        precondition(full.fullAccessWarning != nil)
        precondition(full.command(prompt: nil) == "codex " + flag)
        precondition(AgentCatalog.localFallback(for: full.id)?.id == "codex-local")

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
    }
}
