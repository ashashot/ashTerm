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
    Ты составляешь роли для AI-агентов, которые пишут и ведут программные проекты в команде.
    Отвечай только одним JSON-объектом, без пояснений и без ``` вокруг.
    """

    /// - Parameter hint: what the user has already said about the role, if anything.
    public static func prompt(title: String, hint: String, icons: [String]) -> String {
        var text = """
        Составь роль агента с названием «\(title)».
        Поля JSON:
        - "summary": одна строка до 70 символов, за что отвечает роль;
        - "instructions": инструкции агенту на русском, обращение на «ты», в таком виде:
          «Ты — <роль>. Твоя зона ответственности — <одно предложение>.», затем разделы
          «Делай:», «Не делай:» и «Согласуй с командой:», в каждом 3–5 коротких пунктов с «- »;
        - "icon": один из: \(icons.joined(separator: ", "));
        - "model": "opus" для сложных рассуждений и архитектуры, "haiku" для простых текстов, иначе "sonnet".
        """
        if !hint.isEmpty {
            text += "\nУчти пожелание пользователя о роли: \(hint)"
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
