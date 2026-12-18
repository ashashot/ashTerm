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

    @Test func theLocalModelFallbackIsOnUnlessTurnedOff() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-state-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url.appendingPathComponent(".ashterm"), withIntermediateDirectories: true)
        // A state written before the setting existed: on by default.
        try #"{"stage":"idea"}"#.write(to: ProjectState.url(for: url.path), atomically: true, encoding: .utf8)
        #expect(ProjectState.load(project: url.path).fallsBackToLocalModel)
        let off = ProjectState(fallsBackToLocalModel: false)
        try off.save(project: url.path)
        #expect(!ProjectState.load(project: url.path).fallsBackToLocalModel)
        let on = ProjectState(fallsBackToLocalModel: true)
        try on.save(project: url.path)
        #expect(ProjectState.load(project: url.path).fallsBackToLocalModel)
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
        #expect(spend.totalUSD == 3)
        #expect(spend.subscriptionTokens == 1_000_000)
        #expect(spend.tokens == 3_000_000)
    }

    private func conversation(_ tokens: Int, output: Int = 0, at time: TimeInterval, session: String) -> UsageRecord {
        let date = Date(timeIntervalSince1970: time)
        let agent = HistoryAgent(sessionID: session, agentSessionID: "c", label: "Claude Code", name: nil, model: nil,
                                 firstSeen: date, lastSeen: date, usage: TokenUsage(input: tokens, output: output),
                                 costUSD: Double(tokens + output) / 100, requests: 1, billing: .api)
        return UsageRecord(sessionID: session, sessionName: "s", directory: "/p", day: date, agent: agent)
    }

    @Test func recordsSavedTogetherAreNotAReset() {
        let records = [conversation(150, at: 10, session: "a"), conversation(100, at: 10, session: "b")]
        #expect(ProjectSpend.of(records, directories: nil).tokens == 150)
        #expect(ProjectSpend.of(records.reversed(), directories: nil).tokens == 150)
    }

    @Test func aCounterThatStartedOverCountsAgain() {
        let records = [conversation(150, at: 10, session: "a"), conversation(40, at: 20, session: "b"),
                       conversation(60, at: 30, session: "c")]
        let spend = ProjectSpend.of(records, directories: nil)
        #expect(spend.tokens == 210)
        #expect(abs(spend.apiUSD - 2.1) < 0.0001)
    }

    @Test func brokenTotalsAreIgnored() {
        let records = [conversation(-5, at: 10, session: "a"), conversation(10, at: 20, session: "b")]
        #expect(ProjectSpend.of(records, directories: nil).tokens == 10)
    }

    @Test func tokensMovedBetweenCategoriesCountOnce() {
        let records = [conversation(100, at: 10, session: "a"), conversation(70, output: 50, at: 20, session: "b")]
        #expect(ProjectSpend.of(records, directories: nil).tokens == 120)
    }

    @Test func agentSharesAddUpToTheProject() {
        func record(_ conversation: String, _ tokens: Int, agent id: String?, directory: String = "/p",
                    billing: ClaudeBilling = .subscription, at time: TimeInterval) -> UsageRecord {
            let date = Date(timeIntervalSince1970: time)
            let agent = HistoryAgent(sessionID: "s\(time)", agentSessionID: conversation, label: "Claude Code", name: nil,
                                     model: nil, firstSeen: date, lastSeen: date, usage: TokenUsage(input: tokens),
                                     costUSD: billing == .api ? 2 : nil, requests: 1, billing: billing, roomAgentID: id)
            return UsageRecord(sessionID: agent.sessionID, sessionName: "s", directory: directory, day: date, agent: agent)
        }
        let history = ProjectSpend.History([
            record("a", 100, agent: "dev", at: 10),
            record("a", 150, agent: "dev", at: 20),
            record("b", 300, agent: "qa", billing: .api, at: 21),
            record("c", 20, agent: nil, at: 22),
            record("d", 999, agent: "dev", directory: "/other", at: 23),
        ])
        let since = Date(timeIntervalSince1970: 15)
        let shares = history.agents(directories: ["/p"], since: since)
        #expect(shares.map(\.agentID) == ["qa", "dev", nil])
        // Only what the resumed conversation added after the start of the period.
        #expect(shares.map(\.spend.tokens) == [300, 50, 20])
        #expect(shares.map(\.spend.apiUSD) == [2, 0, 0])
        #expect(shares.reduce(0) { $0 + $1.spend.tokens } == history.spend(directories: ["/p"], since: since).tokens)
        #expect(history.agents(directories: ["/none"]).isEmpty)
    }

    @Test func aResumedConversationIsNotCountedTwice() {
        func record(_ tokens: Int, cost: Double, at time: TimeInterval) -> UsageRecord {
            let date = Date(timeIntervalSince1970: time)
            let agent = HistoryAgent(sessionID: "s\(time)", agentSessionID: "c", label: "Claude Code", name: nil,
                                     model: nil, firstSeen: date, lastSeen: date, usage: TokenUsage(input: tokens),
                                     costUSD: cost, requests: 1, billing: .api)
            return UsageRecord(sessionID: agent.sessionID, sessionName: "s", directory: "/p", day: date, agent: agent)
        }
        let records = [record(150, cost: 1.5, at: 20), record(100, cost: 1, at: 10), record(0, cost: 0, at: 25),
                       record(30, cost: 0.25, at: 30)]
        let all = ProjectSpend.of(records, directories: nil)
        #expect(all.tokens == 180)
        #expect(all.apiUSD == 1.75)
        let later = ProjectSpend.of(records, directories: ["/p"], since: Date(timeIntervalSince1970: 15))
        #expect(later.tokens == 80)
        #expect(later.apiUSD == 0.75)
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

    @Test func theReachedWindowIsReported() throws {
        let input = #"{"rate_limits":{"five_hour":{"used_percentage":100},"seven_day":{"used_percentage":18}}}"#
        let limits = try #require(UsageLimits.parse(statusInput: Data(input.utf8)))
        #expect(limits.reachedWindow == .fiveHour)
        let calm = #"{"rate_limits":{"five_hour":{"used_percentage":99.9},"seven_day":{"used_percentage":18}}}"#
        let calmLimits = try #require(UsageLimits.parse(statusInput: Data(calm.utf8)))
        #expect(calmLimits.reachedWindow == nil)
        let weekly = #"{"rate_limits":{"five_hour":{"used_percentage":10},"seven_day":{"used_percentage":100}}}"#
        let weeklyLimits = try #require(UsageLimits.parse(statusInput: Data(weekly.utf8)))
        #expect(weeklyLimits.reachedWindow == .sevenDay)
        let empty = UsageLimits(fiveHour: nil, sevenDay: nil, updatedAt: Date(timeIntervalSince1970: 0))
        #expect(empty.reachedWindow == nil)
    }

    @Test func quotaErrorsInTheOutputAreRecognized() {
        #expect(UsageLimits.reportsQuotaError(in: "Error: quota exceeded"))
        #expect(UsageLimits.reportsQuotaError(in: "You've hit your limit · resets 3pm"))
        #expect(UsageLimits.reportsQuotaError(in: "429 RATE_LIMIT exceeded"))
        #expect(UsageLimits.reportsQuotaError(in: "RESOURCE_EXHAUSTED: your quota has been depleted"))
        #expect(!UsageLimits.reportsQuotaError(in: "All tests passed, the API is ready."))
        // Agents that discuss quotas and limits in their work are not out of quota.
        #expect(!UsageLimits.reportsQuotaError(in: "Spread tasks by quota and add a rate limit to the usage limit panel"))
        #expect(UsageLimits.reportsQuotaError(in: "You've hit your usage limit. Try again later."))
        #expect(!UsageLimits.reportsQuotaError(in: ""))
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
