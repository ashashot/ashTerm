import Foundation

public enum ProcessKind: String, Sendable, CaseIterable {
    case agent
    case mcpServer
    case devServer
    case build
    case shell
    case other
}

public struct ProcessClassification: Sendable, Equatable {
    public let kind: ProcessKind
    /// Human-readable name for known tools, e.g. "Claude Code".
    public let label: String?

    public init(kind: ProcessKind, label: String? = nil) {
        self.kind = kind
        self.label = label
    }
}

/// Rule-based guess at what a process is. Rules will move to a user-editable config later.
public enum ProcessClassifier {
    private static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "tcsh", "nu"]
    private static let runtimes: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby"]
    private static let buildTools: Set<String> = [
        "xcodebuild", "swift-build", "swift-frontend", "swift-test", "cargo", "rustc",
        "make", "gradle", "go", "tsc", "webpack", "esbuild", "pytest", "jest", "vitest",
    ]
    private static let packageManagers: Set<String> = ["npm", "pnpm", "yarn", "bun", "npx"]
    private static let devServers = ["vite", "next-server", "next dev", "webpack-dev-server", "uvicorn",
                                     "gunicorn", "rails server", "puma", "flask run", "astro dev", "nuxt"]

    private struct Agent {
        let label: String
        let executable: String
        let packageMarkers: [String]
    }

    private static let agents: [Agent] = [
        Agent(label: "Claude Code", executable: "claude", packageMarkers: ["@anthropic-ai/claude-code", "/claude-code/"]),
        Agent(label: "Codex", executable: "codex", packageMarkers: ["@openai/codex", "/codex-cli/"]),
        Agent(label: "Gemini CLI", executable: "gemini", packageMarkers: ["@google/gemini-cli"]),
        Agent(label: "Antigravity CLI", executable: "agy", packageMarkers: []),
        Agent(label: "Aider", executable: "aider", packageMarkers: ["/aider/"]),
        Agent(label: "opencode", executable: "opencode", packageMarkers: ["opencode-ai"]),
        Agent(label: "Copilot CLI", executable: "copilot", packageMarkers: ["@github/copilot"]),
    ]

    public static func classify(_ process: ProcessRecord) -> ProcessClassification {
        // Login shells show up as "-zsh".
        let name = process.displayName.hasPrefix("-") ? String(process.displayName.dropFirst()) : process.displayName
        let arguments = process.arguments ?? []
        let commandLine = arguments.joined(separator: " ")

        for agent in agents {
            if name == agent.executable
                || (runtimes.contains(name) && agent.packageMarkers.contains(where: commandLine.contains)) {
                return ProcessClassification(kind: .agent, label: agent.label)
            }
        }
        if shells.contains(name) {
            return ProcessClassification(kind: .shell)
        }
        if commandLine.contains("mcp-server") || commandLine.contains("@modelcontextprotocol")
            || commandLine.range(of: #"\bmcp\b"#, options: .regularExpression) != nil {
            return ProcessClassification(kind: .mcpServer)
        }
        if devServers.contains(where: commandLine.contains) {
            return ProcessClassification(kind: .devServer)
        }
        if buildTools.contains(name) {
            return ProcessClassification(kind: .build)
        }
        if !process.listeningPorts.isEmpty, runtimes.contains(name) || packageManagers.contains(name) {
            return ProcessClassification(kind: .devServer)
        }
        if packageManagers.contains(name) {
            return ProcessClassification(kind: .build)
        }
        return ProcessClassification(kind: .other)
    }
}
