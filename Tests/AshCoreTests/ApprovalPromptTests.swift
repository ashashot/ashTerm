import Testing
@testable import AshCore

@Suite struct ApprovalPromptTests {
    @Test func findsClaudePermissionMenu() {
        let screen = """
        ⏺ Bash(rm -rf build)
        ╭──────────────────────────────────────╮
        │ Bash command                         │
        │   rm -rf build                       │
        │ Do you want to proceed?              │
        │ ❯ 1. Yes                             │
        │   2. Yes, and don't ask again        │
        │   3. No, and tell Claude what to do  │
        ╰──────────────────────────────────────╯
        """
        #expect(ApprovalPrompt.find(in: screen)?.question == "Do you want to proceed?")
    }

    @Test func findsCodexApproval() {
        let screen = """
        Would you like to run the following command?
        $ npm test
        › 1. Yes, proceed (y)
          2. No, and tell Codex what to do differently (esc)
        """
        #expect(ApprovalPrompt.find(in: screen)?.question == "Would you like to run the following command?")
    }

    @Test func findsGeminiConfirmation() {
        let screen = """
        │ Allow execution of: 'git push'?   │
        │ ● 1. Allow once                   │
        │   2. No, suggest changes (esc)    │
        """
        #expect(ApprovalPrompt.find(in: screen)?.question == "Allow execution of: 'git push'?")
    }

    @Test func ignoresQuestionInAnswerText() {
        let screen = """
        ⏺ Done. Do you want to add tests as well?
        >
        ? for shortcuts
        """
        #expect(ApprovalPrompt.find(in: screen) == nil)
    }

    @Test func ignoresIdlePrompt() {
        #expect(ApprovalPrompt.find(in: "> \n? for shortcuts") == nil)
    }

    @Test func keysPerAgent() {
        #expect(ApprovalPrompt.keys(forExecutable: "codex").approve == "y")
        #expect(ApprovalPrompt.keys(forExecutable: "claude").approve == "\r")
        #expect(ApprovalPrompt.keys(forExecutable: "gemini").reject == "\u{1b}")
    }
}
