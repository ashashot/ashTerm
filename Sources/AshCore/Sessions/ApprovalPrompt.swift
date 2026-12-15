import Foundation

/// A question a CLI agent shows on its screen and waits for the user to answer — a permission
/// to run a command, edit a file, trust a folder. The dashboard lists these and answers them
/// with the keys the agent's own menu expects.
public struct ApprovalPrompt: Equatable, Sendable {
    /// The line that asks, cleaned of box-drawing and menu marks.
    public let question: String

    /// Lines that open an agent's permission menu. Matched case-insensitively.
    static let markers = [
        // Claude Code
        "Do you want to",
        // Codex
        "Would you like to", "Allow command", "Do you trust", "Press enter to confirm",
        // Gemini CLI
        "Allow execution", "Waiting for user confirmation", "Apply this change",
    ]

    /// The question on the screen, if the agent shows a permission menu. The last matching
    /// line wins: older questions scroll up and stay visible above the live one. A question
    /// counts only with a menu of choices under it, so an agent merely writing "Do you want
    /// to…" in its answer is not mistaken for one.
    public static func find(in screen: String) -> ApprovalPrompt? {
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard let index = lines.lastIndex(where: { line in markers.contains { line.localizedCaseInsensitiveContains($0) } })
        else { return nil }
        let menu = lines[(index + 1)...].prefix(8).map(clean)
        guard menu.contains(where: isChoice) else { return nil }
        let question = clean(lines[index])
        return question.isEmpty ? nil : ApprovalPrompt(question: question)
    }

    /// The first choice of a menu: "1. Yes", "Yes, proceed (y)", "Allow once".
    static func isChoice(_ line: String) -> Bool {
        line.hasPrefix("1.") || line.hasPrefix("1)") || line.hasPrefix("Yes") || line.hasPrefix("Allow once")
    }

    /// Strips the frame and selection marks the agents draw around their menus.
    static func clean(_ line: String) -> String {
        let marks = CharacterSet(charactersIn: "│┃║|╭╮╰╯─━═>❯›•·*⏺✻●○▌").union(.whitespaces)
        return line.trimmingCharacters(in: marks)
    }

    /// The keys that answer an agent's permission menu. Every agent tested opens it with
    /// "allow once" highlighted, and backs out of it with Escape.
    public struct Keys: Equatable, Sendable {
        public let approve: String
        public let reject: String
    }

    public static func keys(forExecutable executable: String?) -> Keys {
        switch executable {
        // Codex binds `y` to "Yes, proceed"; Enter would take whichever line is highlighted.
        case "codex": Keys(approve: "y", reject: "\u{1b}")
        default: Keys(approve: "\r", reject: "\u{1b}")
        }
    }
}
