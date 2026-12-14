import AshCore
import Foundation

/// Asks the user's own Claude Code for a role draft: one print-mode request on the fast model,
/// with no tools, no customizations and no saved conversation. It uses the user's plan.
enum RoleGenerator {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static func generate(title: String, hint: String, icons: [String]) async throws -> RoleGeneration.Draft {
        guard let claude = AgentCatalog.path(of: "claude") else {
            throw Failure(errorDescription: "Claude Code not found. Install it: npm i -g @anthropic-ai/claude-code")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: claude)
        process.arguments = ["-p", "--model", "haiku", "--tools", "", "--safe-mode", "--strict-mcp-config",
                             "--no-session-persistence", "--system-prompt", RoleGeneration.systemPrompt]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "CLAUDECODE")
        // An app started from Finder has a short PATH; a node-based `claude` needs more of it.
        environment["PATH"] = URL(fileURLWithPath: claude).deletingLastPathComponent().path
            + ":/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        try process.run()
        try? input.fileHandleForWriting.write(contentsOf: Data(RoleGeneration.prompt(title: title, hint: hint, icons: icons).utf8))
        try? input.fileHandleForWriting.close()

        let timeout = Task {
            try await Task.sleep(for: .seconds(90))
            process.terminate()
        }
        defer { timeout.cancel() }
        let answer = await withTaskCancellationHandler {
            await Task.detached {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return String(decoding: data, as: UTF8.self)
            }.value
        } onCancel: {
            process.terminate()
        }
        try Task.checkCancellation()

        if process.terminationReason == .uncaughtSignal {
            throw Failure(errorDescription: "Claude Code did not answer within 90 seconds.")
        }
        guard process.terminationStatus == 0, let draft = RoleGeneration.parse(answer, icons: icons) else {
            let reason = answer.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)
            throw Failure(errorDescription: reason.isEmpty ? "Claude Code returned nothing." : "It did not work: \(reason)")
        }
        return draft
    }
}
