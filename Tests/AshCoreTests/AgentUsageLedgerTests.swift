import Foundation
import Testing
@testable import AshCore

@Suite struct AgentUsageLedgerTests {
    @discardableResult
    private func record(_ ledger: inout AgentUsageLedger, _ tokens: Int, cost: Double? = nil,
                        billing: ClaudeBilling = .api, conversation: String = "c", room: String = "main",
                        tasks: [String] = []) -> [String: Double] {
        ledger.record(conversation: conversation, usage: TokenUsage(input: tokens), costUSD: cost, billing: billing,
                      agentID: "a", name: "dev", roomID: room, taskIDs: tasks)
    }

    @Test func countsDeltasOnceAndByRoom() {
        var ledger = AgentUsageLedger(data: nil)
        record(&ledger, 0, cost: 0)
        record(&ledger, 100, cost: 1)
        record(&ledger, 100, cost: 1)
        record(&ledger, 150, cost: 1.5, room: "qa")
        #expect(ledger.rows() == [.init(id: "a", name: "dev", tokens: 150, apiUSD: 1.5, subscriptionTokens: 0)])
        #expect(ledger.rows(roomID: "main").first?.tokens == 100)
        #expect(ledger.rows(roomID: "qa").first?.apiUSD == 0.5)
        #expect(ledger.rows(taskID: "t").isEmpty)
    }

    @Test func splitsBetweenTasksWithoutLosingTokens() {
        var ledger = AgentUsageLedger(data: nil)
        record(&ledger, 0, cost: 0)
        let charges = record(&ledger, 11, cost: 3, tasks: ["b", "a", "c", "a"])
        #expect(charges == ["a": 1, "b": 1, "c": 1])
        #expect(["a", "b", "c"].map { ledger.rows(taskID: $0).first?.tokens ?? 0 } == [4, 4, 3])
        #expect(ledger.rows().first?.tokens == 11)
    }

    @Test func aResumedOrResetConversationStartsFromWhereItIs() {
        var ledger = AgentUsageLedger(data: nil)
        record(&ledger, 1000, cost: 10)
        #expect(ledger.rows().isEmpty)
        record(&ledger, 1100, cost: 11)
        // Unreadable transcript, then the same totals again.
        record(&ledger, 0, cost: 0)
        record(&ledger, 1100, cost: 11)
        #expect(ledger.rows().first?.tokens == 100)
        // The counter started over: no charge for it, then deltas again.
        record(&ledger, 50, cost: 0.5)
        record(&ledger, 70, cost: 0.7)
        #expect(ledger.rows().first?.tokens == 120)

        var restarted = AgentUsageLedger(data: ledger.data)
        record(&restarted, 500, cost: 5)
        #expect(restarted.rows() == ledger.rows())
    }

    @Test func onlyTheAPIIsPriced() {
        var ledger = AgentUsageLedger(data: nil)
        for billing in [ClaudeBilling.subscription, .local] {
            record(&ledger, 0, billing: billing, conversation: billing.rawValue)
            #expect(record(&ledger, 10, cost: 5, billing: billing, conversation: billing.rawValue) == ["": 0])
        }
        // An unknown price counts tokens only.
        record(&ledger, 0, conversation: "unknown")
        record(&ledger, 10, conversation: "unknown")
        #expect(ledger.rows() == [.init(id: "a", name: "dev", tokens: 30, apiUSD: 0, subscriptionTokens: 10)])
    }

    @Test func switchingFromSubscriptionChargesOnlyNewTurns() {
        var ledger = AgentUsageLedger(data: nil)
        record(&ledger, 900, billing: .subscription)
        record(&ledger, 1000, cost: 10)
        #expect(ledger.rows().first?.apiUSD == 1)
    }

    @Test func movedTokensAndNewTariffsAreNotNewSpending() {
        var ledger = AgentUsageLedger(data: nil)
        func record(input: Int, output: Int, cost: Double) {
            ledger.record(conversation: "c", usage: TokenUsage(input: input, output: output), costUSD: cost,
                          billing: .api, agentID: "a", name: "dev", roomID: "main", taskIDs: [])
        }
        record(input: 100, output: 0, cost: 1)
        record(input: 100, output: 0, cost: 2)
        record(input: 40, output: 60, cost: 3)
        #expect(ledger.rows().isEmpty)
        record(input: 30, output: 90, cost: 4)
        #expect(ledger.rows().first?.tokens == 20)
        #expect(ledger.rows().first?.apiUSD == 1)
    }

    @Test(arguments: [Double.nan, .infinity, -1])
    func aBrokenPriceIsUnknownAndTheLedgerStillSaves(broken: Double) {
        var ledger = AgentUsageLedger(data: nil)
        record(&ledger, 900, cost: broken)
        record(&ledger, 1000, cost: 10)
        #expect(ledger.rows().first?.apiUSD == 1)
        record(&ledger, 1100, cost: broken)
        #expect(ledger.rows().first?.tokens == 200)
        #expect(AgentUsageLedger(data: ledger.data).rows() == ledger.rows())
    }

    @Test func hugePricesDoNotBreakSaving() {
        var ledger = AgentUsageLedger(data: nil)
        for conversation in ["a", "b"] {
            record(&ledger, 0, cost: 0, conversation: conversation)
            record(&ledger, 1, cost: .greatestFiniteMagnitude, conversation: conversation)
        }
        #expect(AgentUsageLedger(data: ledger.data).rows() == ledger.rows())
        #expect(ledger.rows().first?.tokens == 2)
    }

    @Test func twoAgentsOfOneTaskKeepTheirOwnSums() {
        var ledger = AgentUsageLedger(data: nil)
        func record(_ agent: String, room: String, _ tokens: Int, cost: Double?, billing: ClaudeBilling) {
            ledger.record(conversation: agent, usage: TokenUsage(input: tokens), costUSD: cost, billing: billing,
                          agentID: agent, name: agent, roomID: room, taskIDs: ["t"])
        }
        // One after the other: the subscription agent first, then the API agent takes the task over.
        record("sub", room: "main", 0, cost: nil, billing: .subscription)
        record("sub", room: "main", 300, cost: nil, billing: .subscription)
        record("api", room: "qa", 0, cost: 0, billing: .api)
        record("api", room: "qa", 100, cost: 2, billing: .api)

        let api = AgentUsageLedger.Row(id: "api", name: "api", tokens: 100, apiUSD: 2, subscriptionTokens: 0)
        let sub = AgentUsageLedger.Row(id: "sub", name: "sub", tokens: 300, apiUSD: 0, subscriptionTokens: 300)
        let restored = AgentUsageLedger(data: ledger.data)
        #expect(restored.rows() == [api, sub])
        #expect(restored.rows(taskID: "t") == [api, sub])
        #expect(restored.rows(roomID: "main") == [sub])
        #expect(restored.rows(roomID: "qa") == [api])
        #expect(restored.rows(roomID: "qa", taskID: "other").isEmpty)
    }

    @Test func aConversationBegunInTheSessionCountsFromItsFirstReading() {
        let start = Date(timeIntervalSince1970: 1000)
        func first(_ usageAt: Date?, startedAt: Date?) -> [AgentUsageLedger.Row] {
            var ledger = AgentUsageLedger(data: nil)
            for _ in 0..<2 {
                ledger.record(conversation: "c", usage: TokenUsage(input: 100), costUSD: 1, billing: .api,
                              agentID: "a", name: "dev", roomID: "main", taskIDs: [],
                              firstUsageAt: usageAt, sessionStartedAt: startedAt)
            }
            return ledger.rows()
        }
        let counted = [AgentUsageLedger.Row(id: "a", name: "dev", tokens: 100, apiUSD: 1, subscriptionTokens: 0)]
        #expect(first(start, startedAt: start) == counted)
        #expect(first(start + 5, startedAt: start) == counted)
        #expect(first(start - 1, startedAt: start).isEmpty)
        #expect(first(nil, startedAt: start).isEmpty)
        #expect(first(start, startedAt: nil).isEmpty)
    }

    @Test func unreadableDataGivesAnEmptyLedger() {
        #expect(AgentUsageLedger(data: Data("x".utf8)).rows().isEmpty)
        #expect(AgentUsageLedger.key("/p") == "agentUsage:/p")
    }
}
