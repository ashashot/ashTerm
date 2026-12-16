import Foundation
// Standalone check for VoiceTaskDraft (the app target cannot be imported by the test target).
// Run from the repository root:
//   { echo 'import Foundation'; sed -n '/VoiceTaskDraft begin/,/VoiceTaskDraft end/p' Sources/AshTermApp/Views/ProjectsSection.swift; } > /tmp/draft.swift
//   swiftc -parse-as-library /tmp/draft.swift Tests/Standalone/VoiceTaskDraftTests.swift -o /tmp/draft-check && /tmp/draft-check

@main @MainActor struct Check {
    static var failures = 0
    static func expect(_ ok: Bool, _ name: String) {
        print(ok ? "ok   " : "FAIL ", name)
        if !ok { failures += 1 }
    }

    static let agents = ["opus", "sonnet", "codex"]

    static func draft(_ text: String, max title: Int = 200, description: Int = 10_000) -> VoiceTaskDraft? {
        try? VoiceTaskDraft.make(from: text, agentNames: agents, maxTitle: title, maxDescription: description)
    }

    static func main() {
        let plain = draft("fix the login crash. It happens after the second attempt")
        expect(plain?.title == "Fix the login crash", "the first sentence is the capitalized title")
        expect(plain?.description == "Fix the login crash. It happens after the second attempt", "the whole text is the description")
        expect(plain?.agentName == nil && plain?.urgent == false, "no agent, not urgent")

        expect(draft("Update the README")?.description == "", "a single sentence has no description")

        let mention = draft("@Opus refactor the mailbox. Keep the API")
        expect(mention?.agentName == "opus", "@name picks the agent, case aside")
        expect(mention?.title == "Refactor the mailbox", "the mention leaves the title")

        expect(draft("@nobody fix it")?.agentName == nil, "an unknown @name is ignored")
        expect(draft("@nobody fix it")?.title == "@nobody fix it", "and kept in the text")

        let spoken = draft("Агенту sonnet поправить отступы в настройках")
        expect(spoken?.agentName == "sonnet", "a spoken Russian lead word names the agent")
        expect(spoken?.title == "Поправить отступы в настройках", "the lead and the name leave the title")
        expect(draft("assign to codex, review the parser")?.agentName == "codex", "assign to NAME")
        expect(draft("write docs for users")?.agentName == nil, "for + a word that is no agent names nobody")

        let urgent = draft("Срочно, упал сборщик на CI. Посмотреть логи")
        expect(urgent?.urgent == true, "срочно marks the task urgent")
        expect(urgent?.title == "Urgent: Упал сборщик на CI", "an opening urgent word becomes the prefix")
        expect(draft("The deploy is broken, fix ASAP")?.title == "Urgent: The deploy is broken, fix ASAP",
               "an urgent word inside stays in the text")

        let long = draft(String(repeating: "word ", count: 100), max: 30)
        expect((long?.title.count ?? 99) <= 30 && long?.title.hasSuffix("…") == true, "a long title is clipped at a word")
        let longDescription = draft("Title. " + String(repeating: "x ", count: 100), description: 50)
        expect((longDescription?.description.count ?? 99) <= 50, "a long description is clipped")

        expect(draft("   \n ") == nil, "empty text makes no draft")
        expect(draft("Urgent") == nil, "an urgent word alone makes no draft")
        expect((try? VoiceTaskDraft.make(from: "", agentNames: [])) == nil, "empty throws")
        expect(VoiceTaskDraft.clip("short", to: 10) == "short", "short text is not clipped")

        print(failures == 0 ? "all passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
