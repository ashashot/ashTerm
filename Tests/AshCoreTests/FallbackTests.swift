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

    @Test func movingForGoodDropsTheLocalModel() {
        var roster = roster()
        roster.agents[0].presetID = "codex-local"
        roster.agents[0].model = "qwen3"
        roster.move("a", toPreset: "codex")
        #expect(roster.agents[0].presetID == "codex")
        #expect(roster.agents[0].model == nil && roster.agents[0].fallback == nil && roster.agents[0].sessionID == nil)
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

    @Test func showingTheMarkersIsNotAnError() throws {
        // The screen of an agent that prints the detector itself or its tests.
        var file = ""
        for path in ["Sources/AshCore/Agents/UsageLimits.swift", "Tests/AshCoreTests/ProjectTests.swift"] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(path)
            file += try String(contentsOf: url, encoding: .utf8)
        }
        let lines = file.split(separator: "\n").map(String.init)
        for start in stride(from: 0, to: lines.count, by: 6) {
            let chunk = lines[start..<min(start + 12, lines.count)].joined(separator: "\n")
            #expect(!UsageLimits.reportsQuotaError(onScreen: chunk), "\(chunk)")
        }
        #expect(!UsageLimits.reportsQuotaError(onScreen: "  42\t\"quota exceeded\", \"limit reached\","))
    }

    @Test func realErrorLinesAreCaught() {
        #expect(UsageLimits.reportsQuotaError(onScreen: "work\n■ You've hit your usage limit. Try again later."))
        #expect(UsageLimits.reportsQuotaError(onScreen: "⎿  API Error: 429 rate_limit exceeded"))
        #expect(UsageLimits.reportsQuotaError(onScreen: "■ {\"error\":{\"message\":\"You exceeded\nyour current quota\",\"code\":\"insufficient_quota\"}}"))
        #expect(UsageLimits.reportsQuotaError(onScreen: "5-hour limit reached ∙ resets 5pm"))
    }

    @Test func variantsOfRealErrorLinesAreCaught() {
        for line in [
            "✕ [API Error: You exceeded your current quota, please check your plan]",
            "Claude usage limit reached. Your limit will reset at 5pm",
            "Claude AI usage limit reached|1760000000",
            "■ stream error: exceeded your current quota",
            "■ unexpected status 429 Too Many Requests: rate limit exceeded",
            "│ ✕ RESOURCE_EXHAUSTED: quota exceeded │",
        ] {
            #expect(UsageLimits.reportsQuotaError(onScreen: "done\n" + line), "\(line)")
        }
    }

    @Test func reportBulletsAreNotErrors() {
        #expect(!UsageLimits.reportsQuotaError(onScreen: "• Quota exceeded handling is now covered by tests"))
        #expect(!UsageLimits.reportsQuotaError(onScreen: "- Rate limit reached case: added a test"))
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
