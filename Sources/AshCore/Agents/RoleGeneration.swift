import Foundation

/// A first draft of a role written by a model from the role's title: what to ask and how to
/// read the answer. The user reviews the draft before saving it.
public enum RoleGeneration {
    public struct Draft: Sendable, Equatable {
        public var summary: String
        public var instructions: String
        /// One of the offered symbols, or `nil`.
        public var icon: String?
        /// "sonnet", "opus" or "haiku", or `nil`.
        public var model: String?
    }

    public static let systemPrompt = """
    You write roles for AI agents that build and maintain software projects as a team.
    Answer with a single JSON object, with no explanations and no ``` around it.
    """

    /// - Parameter hint: what the user has already said about the role, if anything.
    public static func prompt(title: String, hint: String, icons: [String]) -> String {
        var text = """
        Write an agent role titled "\(title)".
        JSON fields:
        - "summary": one line of at most 70 characters saying what the role is responsible for;
        - "instructions": instructions for the agent in English, in the second person, shaped like this:
          "You are <role>. You are responsible for <one sentence>.", then the sections
          "Do:", "Don't:" and "Agree with the team:", each with 3–5 short items starting with "- ";
        - "icon": one of: \(icons.joined(separator: ", "));
        - "model": "opus" for hard reasoning and architecture, "haiku" for simple texts, otherwise "sonnet".
        """
        if !hint.isEmpty {
            text += "\nTake into account what the user wants from the role: \(hint)"
        }
        return text
    }

    /// Reads the JSON object out of the model's answer, whatever surrounds it.
    public static func parse(_ answer: String, icons: [String]) -> Draft? {
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(answer[start...end].utf8)) as? [String: Any],
              let instructions = (object["instructions"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !instructions.isEmpty
        else { return nil }
        let summary = (object["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Draft(
            summary: summary,
            instructions: instructions,
            icon: (object["icon"] as? String).flatMap { icons.contains($0) ? $0 : nil },
            model: (object["model"] as? String).flatMap { ["sonnet", "opus", "haiku"].contains($0) ? $0 : nil }
        )
    }
}
