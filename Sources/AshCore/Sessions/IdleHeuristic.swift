import Foundation

/// Guesses whether a CLI agent that reports no status of its own (Codex, Gemini CLI, Antigravity
/// CLI) waits for input: its spinner keeps printing while it works, so a silent screen means it is done —
/// unless it is a question, where a typed line would answer it.
public enum IdleHeuristic {
    public static let quietSeconds: TimeInterval = 5
    /// Long enough not to add a note to a line the user is still typing.
    public static let untouchedSeconds: TimeInterval = 30

    private static let questions = [
        // Codex
        "Would you like to", "Press enter to confirm", "Press enter to continue", "Do you trust",
        // Gemini CLI
        "Allow execution", "Allow once", "Waiting for user confirmation",
    ]

    /// - Parameter screen: the text visible in the terminal right now.
    public static func isWaiting(screen: String, sinceOutput: TimeInterval, sinceInput: TimeInterval) -> Bool {
        sinceOutput >= quietSeconds && sinceInput >= untouchedSeconds
            && !questions.contains { screen.localizedCaseInsensitiveContains($0) }
    }
}
