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
