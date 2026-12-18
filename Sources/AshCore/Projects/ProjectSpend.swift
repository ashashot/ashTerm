import Foundation

/// What agents used in one project.
public struct ProjectSpend: Sendable, Equatable {
    public var tokens = 0
    /// Billed per token through the API.
    public var apiUSD = 0.0
    /// The part of `tokens` covered by a subscription: it has a limit, not a price.
    public var subscriptionTokens = 0

    /// Only real bills; a subscription is never priced at API rates.
    public var totalUSD: Double { apiUSD }

    public init() {}

    private mutating func add(tokens: Int, costUSD: Double, billing: ClaudeBilling) {
        self.tokens += tokens
        switch billing {
        case .api: apiUSD += costUSD
        case .subscription: subscriptionTokens += tokens
        case .local: break
        }
    }

    /// The part of a project's usage that belongs to one room agent.
    public struct AgentShare: Sendable, Equatable {
        /// The room agent's ID; `nil` for sessions started outside the rooms.
        public let agentID: String?
        public var spend: ProjectSpend
    }

    /// - Parameters:
    ///   - directories: the project folder and the worktrees its agents work in; `nil` for everywhere.
    ///   - since: only usage seen from this moment on. Pass earlier records too: a resumed
    ///     conversation repeats its totals, and they tell what is new.
    public static func of(_ records: [UsageRecord], directories: [String]?, since: Date = .distantPast) -> ProjectSpend {
        History(records).spend(directories: directories, since: since)
    }

    /// The records turned into what each of them added, once, to be asked about many times.
    public struct History: Sendable {
        private struct Step: Sendable {
            let directory: String
            let agentID: String?
            let date: Date
            let billing: ClaudeBilling
            let tokens: Int
            let costUSD: Double
        }

        private let steps: [Step]

        public init(_ records: [UsageRecord]) {
            var seen: [String: UsageSnapshot] = [:]
            // Sessions saved at the same moment: the larger totals are the newer ones.
            let ordered = records.sorted {
                ($0.agent.lastSeen, $0.agent.usage.total, $0.sessionID) < ($1.agent.lastSeen, $1.agent.usage.total, $1.sessionID)
            }
            steps = ordered.compactMap { record in
                let agent = record.agent
                let current = UsageSnapshot(usage: agent.usage, costUSD: agent.billing == .api ? agent.costUSD : nil)
                let key = agent.label + ":" + agent.agentSessionID
                // A record read before its transcript was, or a broken one, says nothing.
                guard current.usage.total > 0 else { return nil }
                // Totals that went down belong to a counter that started over.
                guard let added = current.increase(over: seen[key] ?? .zero) ?? current.increase(over: .zero) else { return nil }
                seen[key] = current
                return Step(directory: record.directory, agentID: agent.roomAgentID, date: agent.lastSeen,
                            billing: agent.billing, tokens: added.tokens, costUSD: added.costUSD)
            }
        }

        public func spend(directories: [String]?, since: Date = .distantPast) -> ProjectSpend {
            selected(directories, since).reduce(into: ProjectSpend()) {
                $0.add(tokens: $1.tokens, costUSD: $1.costUSD, billing: $1.billing)
            }
        }

        /// The same usage split by room agent, the heaviest first. The parts add up to `spend`.
        public func agents(directories: [String]?, since: Date = .distantPast) -> [AgentShare] {
            var shares: [String?: ProjectSpend] = [:]
            for step in selected(directories, since) {
                shares[step.agentID, default: ProjectSpend()]
                    .add(tokens: step.tokens, costUSD: step.costUSD, billing: step.billing)
            }
            return shares.map { AgentShare(agentID: $0.key, spend: $0.value) }
                .sorted { ($1.spend.tokens, $0.agentID ?? "") < ($0.spend.tokens, $1.agentID ?? "") }
        }

        private func selected(_ directories: [String]?, _ since: Date) -> [Step] {
            steps.filter { step in
                guard step.date >= since else { return false }
                guard let directories else { return true }
                return directories.contains { step.directory == $0 || step.directory.hasPrefix($0 + "/") }
            }
        }
    }
}
