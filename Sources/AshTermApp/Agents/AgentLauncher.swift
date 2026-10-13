import Foundation

/// A ready-made command line for starting an agent.
struct AgentPreset: Identifiable, Hashable {
    let id: String
    let title: String
    /// Executable to look for in PATH, e.g. `claude`.
    let executable: String
    let command: String
    /// Commands taking a first prompt as a trailing argument (`claude "fix the tests"`).
    var acceptsPrompt = true

    func command(prompt: String?) -> String {
        let base = AgentInstructions.apply(to: command, executable: executable)
        guard acceptsPrompt, let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return base
        }
        return base + " " + Shell.quote(prompt)
    }
}

/// The user's standing wishes for every agent started from ashTerm (Settings → Agents).
///
/// Claude Code receives them as extra system prompt on each launch, so they hold in every project
/// and conversation, including resumed ones. The text goes through a file: it may be long and
/// multi-line, which is awkward to type into a shell prompt.
enum AgentInstructions {
    static var text: String {
        (UserDefaults.standard.string(forKey: Preferences.agentInstructions) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var fileURL: URL { HistoryRecorder.supportDirectory.appendingPathComponent("agent-instructions.md") }

    /// Inserts the flag right after the executable: `claude --resume` → `claude --append-system-prompt "$(cat …)" --resume`.
    static func apply(to command: String, executable: String) -> String {
        let text = text
        guard executable == "claude", !text.isEmpty, command.hasPrefix(executable) else { return command }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: fileURL, atomically: true, encoding: .utf8)
        } catch {
            return command
        }
        let flag = " --append-system-prompt \"$(cat \(Shell.quote(fileURL.path)))\""
        return executable + flag + command.dropFirst(executable.count)
    }
}

enum AgentCatalog {
    static let presets: [AgentPreset] = [
        AgentPreset(id: "claude", title: "Claude Code", executable: "claude", command: "claude"),
        AgentPreset(id: "claude-continue", title: "Claude Code — продолжить последний разговор",
                    executable: "claude", command: "claude --continue", acceptsPrompt: false),
        AgentPreset(id: "claude-resume", title: "Claude Code — выбрать разговор",
                    executable: "claude", command: "claude --resume", acceptsPrompt: false),
        AgentPreset(id: "claude-skip-permissions", title: "Claude Code — без подтверждений",
                    executable: "claude", command: "claude --dangerously-skip-permissions"),
    ]

    static var defaultPreset: AgentPreset { presets[0] }

    static func preset(id: String) -> AgentPreset? {
        presets.first { $0.id == id }
    }

    /// An app started from Finder gets a minimal PATH, so also look where CLI installers put
    /// things. The login shell in each session has the real PATH, this is only for the UI hint.
    static func isInstalled(_ executable: String) -> Bool {
        let home = NSHomeDirectory()
        var directories = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        directories += ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin",
                        "\(home)/.bun/bin", "\(home)/.volta/bin"]
        return directories.contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(executable)") }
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
    case empty, swiftPackage, node, python

    var id: String { rawValue }

    var title: String {
        switch self {
        case .empty: "Пустой"
        case .swiftPackage: "Swift Package"
        case .node: "Node.js"
        case .python: "Python"
        }
    }

    var gitignore: String {
        switch self {
        case .empty: ".DS_Store\n"
        case .swiftPackage: ".DS_Store\n.build/\n.swiftpm/\n*.xcodeproj/xcuserdata/\n"
        case .node: ".DS_Store\nnode_modules/\ndist/\n.env\n"
        case .python: ".DS_Store\n.venv/\n__pycache__/\n*.pyc\n.env\n"
        }
    }

    /// Runs in the new session, so its output is visible.
    func setupCommand(projectName: String) -> String? {
        switch self {
        case .empty: nil
        case .swiftPackage: "swift package init --type executable --name \(Shell.quote(Self.swiftName(projectName)))"
        case .node: "npm init -y"
        case .python: "python3 -m venv .venv"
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
        case .emptyName: "Введите название проекта."
        case .invalidName: "Название не может содержать «/» или начинаться с точки."
        case .notEmpty(let path): "Папка \(path) уже существует и не пуста."
        case .gitFailed: "Не удалось выполнить git init."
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
        try fileManager.createDirectory(atPath: directory, withIntermediateDirectories: true)

        if request.createReadme {
            try "# \(name)\n".write(toFile: directory + "/README.md", atomically: true, encoding: .utf8)
        }
        if request.initializeGit {
            try request.template.gitignore.write(toFile: directory + "/.gitignore", atomically: true, encoding: .utf8)
            try runGitInit(in: directory)
        }

        let commands = [
            request.template.setupCommand(projectName: name),
            request.preset?.command(prompt: request.prompt),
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
