import Foundation
import Testing
@testable import AshCore

@Suite struct RoleLaunchPlanTests {
    @Test func parsesProvidersFromModelNames() {
        #expect(ModelRoute.parse("sonnet") == ModelRoute(executable: "claude", model: "sonnet"))
        #expect(ModelRoute.parse("gpt-5")?.executable == "codex")
        #expect(ModelRoute.parse("gemini-2.5-pro")?.executable == "gemini")
        #expect(ModelRoute.parse("codex:gpt-5") == ModelRoute(executable: "codex", model: "gpt-5"))
        #expect(ModelRoute.parse("mystery") == nil)
        #expect(ModelRoute.parse("mystery", provider: "gemini")?.executable == "gemini")
        #expect(ModelRoute.parse("  ") == nil)
    }

    @Test func choosesPreferredThenFallback() {
        let all: (ModelRoute) -> Bool = { _ in true }
        let first = ModelSelector.select(preferred: "opus", fallbacks: ["sonnet"], isAvailable: all)
        #expect(first?.route.model == "opus")
        #expect(first?.isFallback == false)

        let noClaudeOpus: (ModelRoute) -> Bool = { $0.model != "opus" }
        let second = ModelSelector.select(preferred: "opus", fallbacks: ["sonnet", "gpt-5"], isAvailable: noClaudeOpus)
        #expect(second?.route.model == "sonnet")
        #expect(second?.isFallback == true)
        #expect(second?.skipped.count == 1)
    }

    @Test func skipsModelsKnownToBeOutAndNeverImitates() {
        let out: Set<ModelRoute> = [ModelRoute(executable: "claude", model: "sonnet")]
        let picked = ModelSelector.select(preferred: "sonnet", fallbacks: ["gpt-5"], isAvailable: { _ in true }, unavailable: out)
        #expect(picked?.route.executable == "codex")
        #expect(ModelSelector.select(preferred: "sonnet", fallbacks: ["gpt-5"], isAvailable: { _ in false }) == nil)
        #expect(ModelSelector.select(preferred: nil, fallbacks: [], isAvailable: { _ in true }) == nil)
    }

    @Test func readsSelectionFromRole() {
        var role = RoleCatalog.builtin[0]
        role.suggestedModel = "mystery"
        role.preferredProvider = "google"
        role.fallbackModels = ["sonnet"]
        let picked = ModelSelector.select(role: role, isAvailable: { $0.executable == "claude" })
        #expect(picked?.route.model == "sonnet")
        #expect(picked?.isFallback == true)
        #expect(ModelRoute.executable(forFamily: "openAI") == "codex")
        #expect(ModelRoute.executable(forFamily: "local") == nil)
    }

    @Test func readOnlyModesClosesWriteTools() {
        #expect(RoleExecutionMode.write.disallowedClaudeTools.isEmpty)
        #expect(RoleExecutionMode.readOnly.disallowedClaudeTools.contains("Edit"))
        #expect(RoleExecutionMode.review.isReadOnly)
        #expect(RoleExecutionMode.write.rule == nil)
    }

    @Test func contextHoldsOnlyOwnRoleTaskAndSkills() {
        let context = LaunchContextBuilder.build(core: "CORE", role: "ROLE", mode: .readOnly, task: "Fix it",
                                                 skills: [("swift", "Use Swift."), ("empty", "  ")])
        #expect(context.text.hasPrefix("CORE\n\nROLE"))
        #expect(context.text.contains("read-only"))
        #expect(context.text.contains("## Task\nFix it"))
        #expect(context.text.contains("### Skill: swift"))
        #expect(!context.text.contains("empty"))
        #expect(context.totalTokens == context.coreTokens + context.roleTokens + context.taskTokens + context.skillTokens)
    }

    @Test func measuresSavingsAgainstFullRegulation() {
        let full = String(repeating: "x", count: 4000)
        let small = LaunchContextBuilder.build(core: String(repeating: "c", count: 400), role: String(repeating: "r", count: 400))
        let saved = LaunchContextBuilder.savings(full: full, context: small)
        #expect(saved > 0.7 && saved < 0.9)
        #expect(LaunchContextBuilder.savings(full: "", context: small) == 0)
    }
}
