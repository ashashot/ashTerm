import Foundation
import Testing
@testable import AshCore

@Suite struct RoleSettingsTests {
    private func storeURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-roles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("roles.json")
    }

    private func decode(_ json: String) throws -> [AgentRole] {
        try JSONDecoder().decode([AgentRole].self, from: Data(json.utf8))
    }

    @Test func oldCustomRolesGetTheDefaults() throws {
        let json = #"[{"id":"designer","title":"Designer","summary":"Mockups","icon":"paintbrush","instructions":"Draw."}]"#
        let role = try #require(try decode(json).first)
        #expect(role.title == "Designer")
        #expect(role.suggestedModel == nil)
        #expect(role.fallbackModels.isEmpty)
        #expect(role.executionMode == .write)
        #expect(role.reasoningEffort == nil)
        #expect(role.tokenBudget == nil)
        #expect(role.effectiveMaxAttempts == AgentRole.defaultMaxAttempts)
    }

    @Test func oldEditsOfBuiltinRolesKeepTheBuiltinSettings() throws {
        // Saved by an older version: no new keys, and the model cleared to "any".
        let json = #"[{"id":"reviewer","title":"Reviewer","summary":"Mine","icon":"checklist","instructions":"Look."}]"#
        let role = try #require(try decode(json).first)
        let builtin = try #require(RoleCatalog.role(id: "reviewer"))
        #expect(role.summary == "Mine")
        #expect(role.executionMode == .review)
        #expect(role.fallbackModels == builtin.fallbackModels)
        #expect(role.reasoningEffort == builtin.reasoningEffort)
        #expect(role.suggestedModel == nil)
    }

    @Test func settingsSurviveSavingAndLoading() throws {
        let store = RoleStore(url: try storeURL())
        let role = AgentRole(id: "scout", title: "Scout", icon: "magnifyingglass", summary: "Looks around",
                             suggestedModel: "gemini-flash", instructions: "Look, don't touch.",
                             preferredProvider: "google", fallbackModels: ["haiku", "gpt-luna"],
                             reasoningEffort: .low, requiredCapabilities: ["browser"],
                             executionMode: .readOnly, tokenBudget: 40_000, maxAttempts: 3)
        try store.save(role)
        #expect(store.all().last == role)
        #expect(store.all().last?.effectiveMaxAttempts == 3)
    }

    @Test func clearingTheModelOfABuiltinRoleIsKept() throws {
        let store = RoleStore(url: try storeURL())
        var architect = try #require(RoleCatalog.role(id: "architect"))
        architect.suggestedModel = nil
        try store.save(architect)
        #expect(store.all().first { $0.id == "architect" }?.suggestedModel == nil)
    }

    @Test func unknownValuesFromANewerVersionDoNotLoseTheRole() throws {
        let json = #"[{"id":"x","title":"X","summary":"","icon":"star","instructions":"x","executionMode":"teleport","reasoningEffort":"ultra"}]"#
        let role = try #require(try decode(json).first)
        #expect(role.executionMode == .write)
        #expect(role.reasoningEffort == nil)
    }

    @Test func modelPreferencesStartWithTheSuggestionWithoutRepeats() {
        let role = AgentRole(id: "x", title: "X", icon: "star", summary: "", suggestedModel: "sonnet",
                             instructions: "x", fallbackModels: [" opus ", "Sonnet", "", "haiku"])
        #expect(role.modelPreferences == ["sonnet", "opus", "haiku"])
        #expect(AgentRole(id: "y", title: "Y", icon: "star", summary: "", instructions: "y", maxAttempts: 0)
            .effectiveMaxAttempts == 1)
    }

    @Test func builtinRolesAreUniqueAndScoutsOnlyRead() throws {
        let ids = RoleCatalog.builtin.map(\.id)
        #expect(Set(ids).count == ids.count)
        for id in ["researcher", "analyst", "mobile", "database", "debugger"] {
            #expect(RoleCatalog.role(id: id) != nil)
        }
        #expect(RoleCatalog.role(id: "researcher")?.executionMode == .readOnly)
        #expect(RoleCatalog.role(id: "security")?.executionMode == .review)
        // Role instructions stay within the 600-token target.
        for role in RoleCatalog.builtin {
            #expect(role.estimatedInstructionTokens <= 600, "\(role.id)")
        }
    }
}
