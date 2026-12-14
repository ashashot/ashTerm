import Foundation
import Testing
@testable import AshCore

@Suite struct ProjectStateTests {
    @Test func savesAndLoads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-state-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #expect(ProjectState.load(project: url.path) == ProjectState())
        let state = ProjectState(stage: .testing, monthlyBudgetUSD: 20,
                                 note: .init(text: "ok", author: "architect", date: Date(timeIntervalSince1970: 1_000)))
        try state.save(project: url.path)
        #expect(ProjectState.load(project: url.path) == state)
    }
}

@Suite struct ProjectSpendTests {
    private func record(_ directory: String, _ billing: ClaudeBilling, cost: Double?) -> UsageRecord {
        let agent = HistoryAgent(sessionID: "s", agentSessionID: UUID().uuidString, label: "Claude Code", name: nil,
                                 model: "claude-sonnet-5-5", firstSeen: Date(), lastSeen: Date(),
                                 usage: TokenUsage(input: 1_000_000), costUSD: cost, requests: 1, billing: billing)
        return UsageRecord(sessionID: "s", sessionName: "s", directory: directory, day: Date(), agent: agent)
    }

    @Test func countsOnlyTheProjectAndSeparatesBillFromEstimate() {
        let records = [
            record("/p/shop", .api, cost: 3),
            record("/p/shop/web", .subscription, cost: nil),
            record("/p/shop-agent", .local, cost: nil),
            record("/p/shopping", .api, cost: 100),
        ]
        let spend = ProjectSpend.of(records, directories: ["/p/shop", "/p/shop-agent"])
        #expect(spend.apiUSD == 3)
        #expect(spend.subscriptionUSD == 2)
        #expect(spend.tokens == 3_000_000)
    }
}

@Suite struct UsageLimitsTests {
    @Test func readsLimitsFromStatusInput() throws {
        let input = #"{"rate_limits":{"five_hour":{"used_percentage":62.5,"resets_at":2000},"seven_day":{"used_percentage":18}}}"#
        let limits = try #require(UsageLimits.parse(statusInput: Data(input.utf8)))
        #expect(limits.fiveHour == .init(usedPercent: 62.5, resetsAt: Date(timeIntervalSince1970: 2000)))
        #expect(limits.sevenDay == .init(usedPercent: 18, resetsAt: nil))
        #expect(UsageLimits.parse(statusInput: Data(#"{"model":{}}"#.utf8)) == nil)
    }

    @Test func findsTheUsersStatusLineProjectFirst() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-limits-\(UUID().uuidString)")
        let config = root.appendingPathComponent("config")
        let project = root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        #expect(UsageLimits.userStatusCommand(projectDirectory: project.path, configDirectory: config) == nil)
        try #"{"statusLine":{"command":"user.sh"}}"#.write(to: config.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        #expect(UsageLimits.userStatusCommand(projectDirectory: project.path, configDirectory: config) == "user.sh")
        try #"{"statusLine":{"command":"project.sh"}}"#.write(to: project.appendingPathComponent(".claude/settings.json"), atomically: true, encoding: .utf8)
        #expect(UsageLimits.userStatusCommand(projectDirectory: project.path, configDirectory: config) == "project.sh")
    }
}
