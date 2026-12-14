import Foundation

/// What agents used in one project.
public struct ProjectSpend: Sendable, Equatable {
    public var tokens = 0
    /// Billed per token through the API.
    public var apiUSD = 0.0
    /// What subscription usage would have cost at API prices: an estimate, not a bill.
    public var subscriptionUSD = 0.0

    public var totalUSD: Double { apiUSD + subscriptionUSD }

    public init() {}

    /// - Parameters:
    ///   - directories: the project folder and the worktrees its agents work in.
    ///   - since: only usage seen from this moment on.
    public static func of(_ records: [UsageRecord], directories: [String], since: Date = .distantPast) -> ProjectSpend {
        var spend = ProjectSpend()
        for record in records where record.agent.lastSeen >= since {
            let inside = directories.contains { record.directory == $0 || record.directory.hasPrefix($0 + "/") }
            guard inside else { continue }
            let usage = record.agent.usage
            spend.tokens += usage.total
            switch record.agent.billing {
            case .api:
                spend.apiUSD += record.agent.costUSD ?? 0
            case .subscription:
                if let model = record.agent.model, let price = ModelPricing.price(for: model) {
                    spend.subscriptionUSD += price.estimate(of: usage)
                }
            case .local:
                break
            }
        }
        return spend
    }
}
