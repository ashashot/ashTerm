import Foundation

/// A conversation's running totals, as any provider reports them.
struct UsageSnapshot: Sendable {
    var usage: TokenUsage
    /// The price of the whole conversation; `nil` when unknown or not billed per token.
    var costUSD: Double?

    static let zero = UsageSnapshot(usage: TokenUsage(), costUSD: 0)

    /// What was added since `previous`, or `nil` when the totals went down: a counter started over.
    /// Tokens are counted by the total, so ones moving between categories are not new.
    func increase(over previous: UsageSnapshot) -> (tokens: Int, costUSD: Double)? {
        let tokens = usage.total - previous.usage.total
        guard tokens >= 0 else { return nil }
        var cost = 0.0
        // A new price for the same tokens (another tariff) is not new spending.
        if tokens > 0, let now = Self.valid(costUSD) {
            if let before = Self.valid(previous.costUSD) {
                cost = max(now - before, 0)
            } else {
                // Earlier turns had no price (a subscription): charge only the share of the new ones.
                cost = now * min(Double(tokens) / Double(usage.total), 1)
            }
        }
        return (tokens, cost)
    }

    /// A broken price is an unknown one.
    private static func valid(_ cost: Double?) -> Double? {
        cost.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
}

/// What each room agent of a project has used, by the room and task it was working on.
public struct AgentUsageLedger: Codable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        /// The room agent's ID, stable across relaunches.
        public let id: String
        public var name: String
        public var tokens: Int
        public var apiUSD: Double
        public var subscriptionTokens: Int
    }

    private struct Entry: Codable {
        let agentID: String
        var name: String
        let roomID: String
        let taskID: String?
        var tokens = 0
        var apiUSD = 0.0
        var subscriptionTokens = 0
    }

    private var entries: [Entry] = []
    /// Kept for this run only: after a restart the first reading of an older conversation is
    /// its starting point, so nothing is counted twice or taken from work done outside ashTerm.
    private var seen: [String: UsageSnapshot] = [:]

    private enum CodingKeys: String, CodingKey { case entries }

    public static func key(_ project: String) -> String { "agentUsage:" + project }

    /// An empty ledger when there is nothing stored, or it cannot be read.
    public init(data: Data?) {
        self = data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    private init() {}

    public var data: Data? { try? JSONEncoder().encode(self) }

    /// One row per agent, optionally only its work in one room or on one task.
    public func rows(roomID: String? = nil, taskID: String? = nil) -> [Row] {
        var rows: [String: Row] = [:]
        for entry in entries where (roomID == nil || entry.roomID == roomID) && (taskID == nil || entry.taskID == taskID) {
            var row = rows[entry.agentID] ?? Row(id: entry.agentID, name: entry.name, tokens: 0, apiUSD: 0, subscriptionTokens: 0)
            row.name = entry.name
            row.tokens += entry.tokens
            row.apiUSD += entry.apiUSD
            row.subscriptionTokens += entry.subscriptionTokens
            rows[entry.agentID] = row
        }
        return rows.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// Takes a conversation's totals and books what is new to the agent, shared by its tasks.
    /// - Parameters:
    ///   - conversation: unique across providers, e.g. "Claude Code:<session id>".
    ///   - taskIDs: the tasks in progress; none books the usage to the agent and room alone.
    ///   - firstUsageAt: the time of the conversation's first request. When it is known to be
    ///     no older than `sessionStartedAt`, the first reading counts in full.
    /// - Returns: the dollars billed through the API to each of `taskIDs`, or to the agent
    ///   under "" without tasks. Empty when nothing was added.
    @discardableResult
    public mutating func record(conversation: String, usage: TokenUsage, costUSD: Double?, billing: ClaudeBilling,
                                agentID: String, name: String, roomID: String, taskIDs: [String],
                                firstUsageAt: Date? = nil, sessionStartedAt: Date? = nil) -> [String: Double] {
        let current = UsageSnapshot(usage: usage, costUSD: billing == .api ? costUSD : nil)
        let previous: UsageSnapshot
        if let known = seen[conversation] {
            // The transcript could not be read this time.
            if usage.total == 0 { return [:] }
            previous = known
        } else if let firstUsageAt, let sessionStartedAt, firstUsageAt >= sessionStartedAt {
            previous = .zero
        } else {
            seen[conversation] = current
            return [:]
        }
        seen[conversation] = current
        guard let added = current.increase(over: previous), added.tokens > 0 else { return [:] }

        let tasks: [String?] = taskIDs.isEmpty ? [nil] : Set(taskIDs).sorted()
        let tokens = added.tokens
        let usd = added.costUSD / Double(tasks.count)
        var charges: [String: Double] = [:]
        for (index, task) in tasks.enumerated() {
            // Whole tokens: the remainder goes one each to the first tasks.
            let share = tokens / tasks.count + (index < tokens % tasks.count ? 1 : 0)
            let position = entries.firstIndex { $0.agentID == agentID && $0.roomID == roomID && $0.taskID == task }
                ?? entries.endIndex
            if position == entries.endIndex {
                entries.append(Entry(agentID: agentID, name: name, roomID: roomID, taskID: task))
            }
            entries[position].name = name
            entries[position].tokens += share
            // Infinity cannot be stored: it would take the whole ledger with it.
            let total = entries[position].apiUSD + usd
            if total.isFinite { entries[position].apiUSD = total }
            if billing == .subscription { entries[position].subscriptionTokens += share }
            charges[task ?? ""] = usd
        }
        return charges
    }
}
