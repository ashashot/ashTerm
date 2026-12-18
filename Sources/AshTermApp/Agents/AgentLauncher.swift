import AshCore
import CryptoKit
import Foundation

/// Who makes the agent; groups presets in menus.
enum AgentFamily: String, CaseIterable {
    case claude, local, openAI, google

    var title: String {
        switch self {
        case .claude: "Claude Code"
        case .local: "Local models"
        case .openAI: "OpenAI"
        case .google: "Google"
        }
    }
}

/// A ready-made command line for starting an agent.
struct AgentPreset: Identifiable, Hashable {
    let id: String
    let title: String
    var family: AgentFamily = .claude
    /// Executable to look for in PATH, e.g. `claude`.
    let executable: String
    let command: String
    /// Commands taking a first prompt as a trailing argument (`claude "fix the tests"`).
    var acceptsPrompt = true
    /// Flag before the first prompt when a bare argument means something else:
    /// `gemini "…"` answers once and exits, `gemini -i "…"` stays interactive.
    var promptFlag: String?
    /// Claude Code or Codex pointed at a local server (Ollama, LM Studio).
    var usesLocalModel = false
    /// Shown when the executable is not found.
    var installHint: String = "npm i -g @anthropic-ai/claude-code"

    var usesCodexFullAccess: Bool { id == "codex-full-access" }

    var fullAccessWarning: String? {
        guard usesCodexFullAccess else { return nil }
        return InterfaceLanguage.current.text("Codex can run commands without approval or sandboxing and change files outside this project. Use only in an isolated environment.")
    }

    /// - Parameters:
    ///   - model: the model to run on ("sonnet", …); for local-model presets it wins over the
    ///     global local model for this one command when non-empty.
    ///   - instructions: what to append to the system prompt; the global wishes by default.
    ///   - workingDirectory: the folder the agent must stay in. Without role instructions (which
    ///     already carry the rule) a text-only instruction to that effect is added.
    func command(prompt: String?, model: String? = nil, instructions: AgentInstructions.Content? = nil,
                 arguments: String? = nil, workingDirectory: String? = nil) -> String {
        let isRole = instructions != nil
        var instructions = instructions
        // Without a role the rule is short enough to travel inline in the command line.
        var inlineText: String?
        if instructions == nil, let workingDirectory {
            if executable == "claude" {
                instructions = AgentInstructions.forWorkspace(workingDirectory)
            } else {
                inlineText = ProjectWorkspaceInstructions.text(root: workingDirectory)
            }
        }
        var base = AgentInstructions.apply(to: command, executable: executable,
                                           instructions: instructions ?? AgentInstructions.global)
        var prompt = prompt
        var promptPrefix = ""
        var resumeInstructions = ""
        // Codex, Gemini and Antigravity only get instructions written for them: a room role or the folder rule.
        if base.hasPrefix(executable), instructions != nil || inlineText != nil {
            if executable == "codex" {
                let value = inlineText.map { Shell.quote("developer_instructions=" + Self.tomlString($0)) }
                    ?? instructions.map { "\"developer_instructions=$(cat \(Shell.quote($0.fileURL.path)))\"" } ?? ""
                base = executable + " -c " + value + base.dropFirst(executable.count)
            } else if executable == "gemini" || executable == "agy" {
                // Gemini and Antigravity have no way to add to their system prompt, so the role
                // opens the conversation.
                let word = inlineText.map(Shell.quote)
                    ?? instructions.map { "\"$(cat \(Shell.quote($0.fileURL.path)))\"" } ?? ""
                let task = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                promptPrefix = word
                let idle = isRole ? "Take on this role, confirm briefly and wait for tasks." : "Follow these rules and wait for tasks."
                prompt = "\n\n" + (task.isEmpty ? idle : "First task: " + task)
                // A resumed conversation takes no prompt, but still gets the text: `-i` keeps it interactive.
                if !acceptsPrompt { resumeInstructions = " -i " + word }
            }
        }
        let arguments = [arguments, executable == "claude" ? Self.settingsArgument(workingDirectory: workingDirectory) : nil]
            .compactMap(\.self).joined(separator: " ")
        if !arguments.isEmpty, base.hasPrefix(executable) {
            base = executable + " " + arguments + base.dropFirst(executable.count)
        }
        if usesLocalModel {
            // The model the agent was stopped on wins for this one command; the global
            // local model is the fallback when the agent has none recorded.
            let own = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let effective = own.isEmpty ? LocalModels.model : own
            if executable == "codex" {
                base += " --oss --local-provider " + LocalModels.codexProvider
            } else {
                base = LocalModels.environmentPrefix(model: own.isEmpty ? nil : own) + base
            }
            if !effective.isEmpty { base += " --model " + Shell.quote(effective) }
        } else if let model, !model.trimmingCharacters(in: .whitespaces).isEmpty {
            base += " --model " + Shell.quote(model)
        }
        guard acceptsPrompt, let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return base + resumeInstructions
        }
        return base + " " + (promptFlag.map { $0 + " " } ?? "") + promptPrefix + Shell.quote(prompt)
    }

    /// A TOML basic string: the JSON escapes of plain text are valid TOML.
    private static func tomlString(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? String(decoding: encoder.encode(text), as: UTF8.self)) ?? "\"\""
    }

    /// One `--settings` value: `ashterm statusline` in front of the user's status line, so the app
    /// learns the subscription's rate limits; and, for an agent bound to a folder, a SessionStart
    /// hook on resume that hands the folder rule to the conversation again, since a resumed
    /// conversation reuses its recorded system prompt and ignores a fresh appended one.
    private static func settingsArgument(workingDirectory: String?) -> String? {
        var settings: [String: Any] = [:]
        if let directory = TerminalSession.cliDirectory {
            settings["statusLine"] = ["type": "command", "command": "\(Shell.quote(directory + "/ashterm")) statusline"]
        }
        if let workingDirectory {
            let output: [String: Any] = ["hookSpecificOutput": [
                "hookEventName": "SessionStart",
                "additionalContext": ProjectWorkspaceInstructions.text(root: workingDirectory)]]
            if let json = try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .withoutEscapingSlashes]) {
                settings["hooks"] = ["SessionStart": [["matcher": "resume", "hooks": [
                    ["type": "command", "command": "printf %s " + Shell.quote(String(decoding: json, as: UTF8.self))]]]]]
            }
        }
        guard !settings.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return "--settings=" + Shell.quote(String(decoding: data, as: UTF8.self))
    }

    /// Short name of the program, for lists of running agents.
    var toolName: String {
        let name = switch executable {
        case "codex": "Codex"
        case "gemini": "Gemini CLI"
        case "agy": "Antigravity CLI"
        default: "Claude Code"
        }
        return usesLocalModel ? name + " (Ollama)" : name
    }

    /// What stops this preset from working right now, if anything.
    var problem: String? {
        if !AgentCatalog.isInstalled(executable) {
            return "`\(executable)` not found. Install it: \(installHint)"
        }
        if usesLocalModel, LocalModels.model.isEmpty {
            return "Choose a model of the local server."
        }
        return nil
    }
}

/// Approval belongs to this Mac's user and is independent of the project's roster.
struct RoomAgentFullAccess {
    let agentID: String
    let project: String
    let directory: String

    private var key: String { "roomAgentFullAccess:" + agentID }

    private var scope: [String] {
        [project, directory].map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path }
    }

    func isApproved(in defaults: UserDefaults = .standard) -> Bool {
        defaults.stringArray(forKey: key) == scope
    }

    func approve(in defaults: UserDefaults = .standard) {
        defaults.set(scope, forKey: key)
    }
}

/// Claude Code or Codex against a local model server. Claude Code needs the Anthropic Messages API:
/// Ollama (0.14+, port 11434) or LM Studio (0.4+, port 1234). Settings → Agents.
enum LocalModels {
    static let defaultServer = "http://localhost:11434"
    static let uzuServerURL = "http://127.0.0.1:\(LocalModelServer.defaultPort)"
    static let builtinServer = LocalModelServer()

    static var useBuiltinUzuServer: Bool {
        UserDefaults.standard.bool(forKey: Preferences.useBuiltinUzuServer)
    }

    static var server: String {
        if useBuiltinUzuServer {
            return uzuServerURL
        }
        let value = (UserDefaults.standard.string(forKey: Preferences.localModelServer) ?? "")
            .trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? defaultServer : value
    }

    static func syncBuiltinServer() async {
        if useBuiltinUzuServer {
            try? await builtinServer.start(port: LocalModelServer.defaultPort)
        } else {
            await builtinServer.stop()
        }
    }

    /// Codex knows its local providers by name and reaches them at their standard addresses.
    static var codexProvider: String {
        server.contains(":1234") ? "lmstudio" : "ollama"
    }

    static var model: String {
        (UserDefaults.standard.string(forKey: Preferences.localModelName) ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Variables for this one command, so the user's own `claude` keeps its login.
    /// Every model alias points at the local model: Claude Code also calls "haiku" for titles and
    /// summaries, and a local server has no such model. `override` is the model the agent was
    /// stopped on, when one is recorded; the global setting is used otherwise.
    static func environmentPrefix(model override: String? = nil) -> String {
        let own = override?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effective = own.isEmpty ? model : own
        var variables = [
            "ANTHROPIC_BASE_URL": server,
            "ANTHROPIC_AUTH_TOKEN": "local",
            "ANTHROPIC_API_KEY": "",
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        ]
        if useBuiltinUzuServer {
            variables["OPENAI_BASE_URL"] = "\(server)/v1"
            variables["OPENAI_API_KEY"] = "local"
        }
        if !effective.isEmpty {
            for alias in ["HAIKU", "SONNET", "OPUS"] { variables["ANTHROPIC_DEFAULT_\(alias)_MODEL"] = effective }
        }
        return variables.keys.sorted().map { "\($0)=\(Shell.quote(variables[$0]!))" }.joined(separator: " ") + " "
    }

    /// Model names the server offers: Ollama's `/api/tags`, otherwise the OpenAI-style `/v1/models`.
    static func fetch(server: String) async throws -> [String] {
        let base = server.hasSuffix("/") ? String(server.dropLast()) : server
        if let names = try? await names(at: base + "/api/tags", list: "models", key: "name") { return names }
        return try await names(at: base + "/v1/models", list: "data", key: "id")
    }

    private static func names(at address: String, list: String, key: String) async throws -> [String] {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object[list] as? [[String: Any]]
        else { throw URLError(.badServerResponse) }
        return items.compactMap { $0[key] as? String }.sorted()
    }
}

/// The user's standing wishes for every agent started from ashTerm (Settings → Agents).
///
/// Claude Code receives them as extra system prompt on each launch, so they hold in every project
/// and conversation, including resumed ones. The text goes through a file: it may be long and
/// multi-line, which is awkward to type into a shell prompt.
enum AgentInstructions {
    /// The text for one launch and the file it travels in.
    struct Content {
        let text: String
        let fileURL: URL
    }

    static var text: String {
        (UserDefaults.standard.string(forKey: Preferences.agentInstructions) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var fileURL: URL { HistoryRecorder.supportDirectory.appendingPathComponent("agent-instructions.md") }

    /// The global wishes, when the user has any.
    static var global: Content? {
        let text = text
        return text.isEmpty ? nil : Content(text: text, fileURL: fileURL)
    }

    /// The folder rule for one directory with the global wishes, as Claude Code takes them: system
    /// prompt. The file is named after a hash of its content, so concurrent launches never clash.
    static func forWorkspace(_ directory: String) -> Content {
        let combined = [text, ProjectWorkspaceInstructions.text(root: directory)]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        let digest = SHA256.hash(data: Data(combined.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let url = fileURL.deletingLastPathComponent().appendingPathComponent("agent-instructions-\(digest).md")
        return Content(text: combined, fileURL: url)
    }

    /// Inserts the flag right after the executable: `claude --resume` → `claude --append-system-prompt "$(cat …)" --resume`.
    static func apply(to command: String, executable: String, instructions: Content?) -> String {
        guard let instructions, !instructions.text.isEmpty, executable == "claude", command.hasPrefix(executable) else {
            return command
        }
        do {
            try FileManager.default.createDirectory(at: instructions.fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try instructions.text.write(to: instructions.fileURL, atomically: true, encoding: .utf8)
        } catch {
            // The file cannot be written: the text travels inline instead of being dropped.
            return executable + " --append-system-prompt " + Shell.quote(instructions.text) + command.dropFirst(executable.count)
        }
        let flag = " --append-system-prompt \"$(cat \(Shell.quote(instructions.fileURL.path)))\""
        return executable + flag + command.dropFirst(executable.count)
    }
}

enum AgentCatalog {
    static let presets: [AgentPreset] = [
        AgentPreset(id: "claude", title: "Claude Code", executable: "claude", command: "claude"),
        AgentPreset(id: "claude-continue", title: "Claude Code — continue the last conversation",
                    executable: "claude", command: "claude --continue", acceptsPrompt: false),
        AgentPreset(id: "claude-resume", title: "Claude Code — choose a conversation",
                    executable: "claude", command: "claude --resume", acceptsPrompt: false),
        AgentPreset(id: "claude-skip-permissions", title: "Claude Code — skip permissions",
                    executable: "claude", command: "claude --dangerously-skip-permissions"),
        AgentPreset(id: "claude-local", title: "Claude Code — local model", family: .local,
                    executable: "claude", command: "claude", usesLocalModel: true),
        AgentPreset(id: "claude-local-continue", title: "Claude Code — local model, continue", family: .local,
                    executable: "claude", command: "claude --continue", acceptsPrompt: false, usesLocalModel: true),
        AgentPreset(id: "codex", title: "Codex", family: .openAI, executable: "codex", command: "codex",
                    installHint: "npm i -g @openai/codex"),
        AgentPreset(id: "codex-full-access", title: "Codex — Full Access", family: .openAI,
                    executable: "codex", command: "codex --dangerously-bypass-approvals-and-sandbox",
                    installHint: "npm i -g @openai/codex"),
        AgentPreset(id: "codex-resume", title: "Codex — continue the last conversation", family: .openAI,
                    executable: "codex", command: "codex resume --last", acceptsPrompt: false,
                    installHint: "npm i -g @openai/codex"),
        AgentPreset(id: "codex-local", title: "Codex — local model", family: .local, executable: "codex",
                    command: "codex", usesLocalModel: true, installHint: "npm i -g @openai/codex"),
        AgentPreset(id: "gemini", title: "Gemini CLI", family: .google, executable: "gemini", command: "gemini",
                    promptFlag: "-i", installHint: "npm i -g @google/gemini-cli"),
        // Google's successor to Gemini CLI: Gemini CLI no longer signs in with a personal Google account.
        AgentPreset(id: "antigravity", title: "Antigravity CLI", family: .google, executable: "agy", command: "agy",
                    promptFlag: "-i", installHint: "download it from https://antigravity.google"),
        AgentPreset(id: "antigravity-continue", title: "Antigravity CLI — continue the last conversation",
                    family: .google, executable: "agy", command: "agy --continue", acceptsPrompt: false,
                    installHint: "download it from https://antigravity.google"),
    ]

    static func presets(in family: AgentFamily, startingWithPrompt: Bool = false) -> [AgentPreset] {
        presets.filter { $0.family == family && (!startingWithPrompt || $0.acceptsPrompt) }
    }

    static var defaultPreset: AgentPreset { presets[0] }

    /// The local preset an agent falls back to when its paid limits run out: Codex stays
    /// Codex, everything else goes to Claude Code on the local server.
    static func localFallback(for presetID: String) -> AgentPreset? {
        guard let current = preset(id: presetID), !current.usesLocalModel else { return nil }
        return preset(id: current.executable == "codex" ? "codex-local" : "claude-local")
    }

    /// The same program on its maker's own models, for an agent recorded on a local one.
    static func cloudCounterpart(of presetID: String) -> AgentPreset? {
        guard let current = preset(id: presetID), current.usesLocalModel else { return nil }
        return presets.first { $0.executable == current.executable && !$0.usesLocalModel }
    }

    static func preset(id: String) -> AgentPreset? {
        presets.first { $0.id == id }
    }

    /// An app started from Finder gets a minimal PATH, so also look where CLI installers put
    /// things. The login shell in each session has the real PATH, this is only for the UI hint.
    static func isInstalled(_ executable: String) -> Bool {
        path(of: executable) != nil
    }

    static func path(of executable: String) -> String? {
        let home = NSHomeDirectory()
        var directories = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        directories += ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin",
                        "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/Library/pnpm", "\(home)/.asdf/shims",
                        "\(home)/.local/share/fnm/aliases/default/bin"]
        // npm packages installed under nvm (Gemini CLI, Codex) live in a folder per Node
        // version, which only the shell's nvm setup puts on PATH: newest version first.
        directories += nodeVersionDirectories("\(home)/.nvm/versions/node")
        return directories.map { "\($0)/\(executable)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func nodeVersionDirectories(_ root: String) -> [String] {
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return versions
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { "\(root)/\($0)/bin" }
    }
}

enum Shell {
    /// Backslash-escapes shell metacharacters, for paths typed at the prompt:
    /// `My File (1).txt` → `My\ File\ \(1\).txt`.
    static func escape(_ value: String) -> String {
        let special = Set(" \t\n\\'\"`$&*()[]{}|;<>?!#~=%^,")
        return String(value.flatMap { special.contains($0) ? ["\\", $0] : [$0] })
    }

    /// Single-quotes a string for zsh/bash: `it's` → `'it'\''s'`.
    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Folders recently opened through the launcher or created as projects.
enum RecentProjects {
    private static let key = "recentProjects"
    private static let limit = 12

    static var all: [String] {
        (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    static func add(_ directory: String) {
        var list = all.filter { $0 != directory }
        list.insert(directory, at: 0)
        UserDefaults.standard.set(Array(list.prefix(limit)), forKey: key)
    }
}

// MARK: - New project

enum ProjectTemplate: String, CaseIterable, Identifiable {
    case empty, swiftPackage, node, python, webApp, apiServer, fullStack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .empty: "Empty"
        case .swiftPackage: "Swift Package"
        case .node: "Node.js"
        case .python: "Python"
        case .webApp: "Web app (web + docs)"
        case .apiServer: "API server (server + db)"
        case .fullStack: "Full stack (web + server + db)"
        }
    }

    /// Folders created in the project root. Package templates keep their code in the root, as their tools expect.
    var areas: [ProjectArea] {
        switch self {
        case .empty, .swiftPackage, .node, .python: [.docs]
        case .webApp: [.web, .docs, .scripts]
        case .apiServer: [.server, .database, .docs, .scripts]
        case .fullStack: [.web, .server, .database, .docs, .scripts]
        }
    }

    var gitignore: String {
        switch self {
        case .empty: ".DS_Store\n"
        case .swiftPackage: ".DS_Store\n.build/\n.swiftpm/\n*.xcodeproj/xcuserdata/\n"
        case .node: ".DS_Store\nnode_modules/\ndist/\n.env\n"
        case .python: ".DS_Store\n.venv/\n__pycache__/\n*.pyc\n.env\n"
        case .webApp, .apiServer, .fullStack: ".DS_Store\n__pycache__/\n*.pyc\n"
        }
    }

    /// Runs in the new session, so its output is visible.
    func setupCommand(projectName: String) -> String? {
        switch self {
        case .empty: nil
        case .swiftPackage: "swift package init --type executable --name \(Shell.quote(Self.swiftName(projectName)))"
        case .node: "npm init -y"
        case .python: "python3 -m venv .venv"
        case .webApp, .apiServer, .fullStack: nil
        }
    }

    /// Swift package names must be identifiers: "my app 2" → "MyApp2".
    static func swiftName(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        let joined = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        guard let first = joined.first else { return "App" }
        return first.isNumber ? "App" + joined : joined
    }
}

struct ProjectRequest {
    var name = ""
    var parentDirectory: String
    var template = ProjectTemplate.empty
    var initializeGit = true
    var createReadme = true
    /// `nil` creates the folder without starting an agent.
    var preset: AgentPreset? = AgentCatalog.defaultPreset
    var prompt = ""

    var directory: String {
        URL(fileURLWithPath: parentDirectory).appendingPathComponent(name.trimmingCharacters(in: .whitespaces)).path
    }
}

enum ProjectError: LocalizedError {
    case emptyName
    case invalidName
    case notEmpty(String)
    case gitFailed

    var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a project name."
        case .invalidName: "The name cannot contain “/” or start with a dot."
        case .notEmpty(let path): "The folder \(path) already exists and is not empty."
        case .gitFailed: "git init failed."
        }
    }
}

enum ProjectCreator {
    /// Creates the folder and starter files.
    /// - Returns: the project directory and the command to type into its new session.
    static func create(_ request: ProjectRequest) throws -> (directory: String, command: String?) {
        let name = request.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw ProjectError.emptyName }
        guard !name.contains("/"), !name.hasPrefix(".") else { throw ProjectError.invalidName }

        let fileManager = FileManager.default
        let directory = request.directory
        if let contents = try? fileManager.contentsOfDirectory(atPath: directory),
           !contents.filter({ $0 != ".DS_Store" }).isEmpty {
            throw ProjectError.notEmpty(directory)
        }
        // An unplugged disk must not be recreated as a folder on the startup disk.
        try ProjectAvailability.requireMountedVolume(for: directory)
        try fileManager.createDirectory(atPath: directory, withIntermediateDirectories: true)

        if request.createReadme {
            try "# \(name)\n".write(toFile: directory + "/README.md", atomically: true, encoding: .utf8)
        }
        if request.initializeGit {
            try request.template.gitignore.write(toFile: directory + "/.gitignore", atomically: true, encoding: .utf8)
            try runGitInit(in: directory)
        }
        try ProjectLayout.scaffold(at: URL(fileURLWithPath: directory), areas: request.template.areas)

        let commands = [
            request.template.setupCommand(projectName: name),
            request.preset?.command(prompt: request.prompt, workingDirectory: directory),
        ].compactMap(\.self)
        RecentProjects.add(directory)
        return (directory, commands.isEmpty ? nil : commands.joined(separator: " && "))
    }

    private static func runGitInit(in directory: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["init", "-q", directory]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ProjectError.gitFailed }
    }
}
