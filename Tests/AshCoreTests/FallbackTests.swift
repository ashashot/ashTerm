import Foundation
import Testing
@testable import AshCore

@Suite struct FallbackTests {
    private func roster() -> Roster {
        var roster = Roster()
        roster.agents = [RoomAgent(id: "a", name: "dev", roleID: "developer", presetID: "claude", model: "opus",
                                   directory: "/tmp", sessionID: "s1")]
        return roster
    }

    @Test func fallBackRemembersOriginAndDetaches() {
        var roster = roster()
        let moved = roster.fallBack("a", toPreset: "claude-local", model: "qwen3", reason: "5-hour limit")
        #expect(moved)
        let agent = roster.agents[0]
        #expect(agent.presetID == "claude-local")
        #expect(agent.model == "qwen3")
        #expect(agent.sessionID == nil)
        #expect(agent.fallback?.presetID == "claude")
        #expect(agent.fallback?.model == "opus")
        // A second fallback keeps the original origin.
        let again = roster.fallBack("a", toPreset: "codex-local", model: "x", reason: "again")
        #expect(!again)
        #expect(roster.agents[0].fallback?.presetID == "claude")
    }

    @Test func switchBackRestores() {
        var roster = roster()
        roster.fallBack("a", toPreset: "claude-local", model: "qwen3", reason: "quota")
        let back = roster.switchBack("a")
        #expect(back)
        let agent = roster.agents[0]
        #expect(agent.presetID == "claude")
        #expect(agent.model == "opus")
        #expect(agent.fallback == nil)
        let twice = roster.switchBack("a")
        #expect(!twice)
    }

    @Test func fallbackSurvivesEncoding() throws {
        var roster = roster()
        roster.fallBack("a", toPreset: "claude-local", model: nil, reason: "quota")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Roster.self, from: encoder.encode(roster))
        #expect(decoded.agents[0].fallback?.presetID == "claude")
    }

    @Test func quotaErrorOnlyAtTheBottom() {
        let old = "rate limit middleware added\n" + Array(repeating: "line", count: 20).joined(separator: "\n")
        #expect(!UsageLimits.reportsQuotaError(onScreen: old))
        #expect(UsageLimits.reportsQuotaError(onScreen: old + "\n5-hour limit reached ∙ resets 5pm"))
    }

    @Test func exhaustedUntilReset() {
        let now = Date()
        let full = UsageLimits(fiveHour: .init(usedPercent: 100, resetsAt: now.addingTimeInterval(600)), sevenDay: nil, updatedAt: now)
        #expect(full.isExhausted(at: now))
        #expect(!full.isExhausted(at: now.addingTimeInterval(700)))
        let room = UsageLimits(fiveHour: .init(usedPercent: 60, resetsAt: nil), sevenDay: nil, updatedAt: now)
        #expect(!room.isExhausted(at: now))
    }
}
