/// Claude API list prices, used to estimate what a session would cost at API rates.
///
/// Subscription users (Pro/Max) do not pay per token; for them this is an equivalent, not a bill.
/// Source: Anthropic first-party API prices as of 2026-10-06. Models missing here get no
/// cost estimate rather than a guessed one.
public struct ModelPrice: Sendable, Equatable {
    /// USD per million tokens.
    public let input: Double
    public let output: Double
    public let cacheRead: Double
    /// Context window in tokens.
    public let contextWindow: Int
    /// Some models charge more above a prompt size (Haiku 5.5 above 100K tokens).
    public let longPrompt: (threshold: Int, input: Double, output: Double)?

    public static func == (lhs: ModelPrice, rhs: ModelPrice) -> Bool {
        lhs.input == rhs.input && lhs.output == rhs.output && lhs.cacheRead == rhs.cacheRead
            && lhs.contextWindow == rhs.contextWindow
            && lhs.longPrompt?.threshold == rhs.longPrompt?.threshold
            && lhs.longPrompt?.input == rhs.longPrompt?.input
            && lhs.longPrompt?.output == rhs.longPrompt?.output
    }

    init(input: Double, output: Double, cacheRead: Double? = nil, contextWindow: Int = 1_000_000,
         longPrompt: (threshold: Int, input: Double, output: Double)? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead ?? input * 0.1
        self.contextWindow = contextWindow
        self.longPrompt = longPrompt
    }

    /// Cost of one request in USD. Cache writes cost 1.25× input (5-minute TTL) or 2× (1 hour).
    public func cost(of usage: TokenUsage, fast: Bool = false) -> Double {
        var inputPrice = input
        var outputPrice = output
        if let longPrompt, usage.prompt > longPrompt.threshold {
            inputPrice = longPrompt.input
            outputPrice = longPrompt.output
        }
        let multiplier = fast ? 2.0 : 1.0
        let dollars = Double(usage.input) * inputPrice
            + Double(usage.output) * outputPrice
            + Double(usage.cacheRead) * cacheRead
            + Double(usage.cacheWrite5m) * inputPrice * 1.25
            + Double(usage.cacheWrite1h) * inputPrice * 2
        return dollars * multiplier / 1_000_000
    }
}

extension ModelPrice {
    /// Rough price of many requests added together: the long-prompt tariff is per request,
    /// so a total must not trigger it.
    public func estimate(of usage: TokenUsage) -> Double {
        let dollars = Double(usage.input) * input
            + Double(usage.output) * output
            + Double(usage.cacheRead) * cacheRead
            + Double(usage.cacheWrite5m) * input * 1.25
            + Double(usage.cacheWrite1h) * input * 2
        return dollars / 1_000_000
    }
}

public enum ModelPricing {
    /// Longest prefix wins, so dated or suffixed IDs (`claude-opus-5-5[1m]`) still match.
    private static let table: [(prefix: String, price: ModelPrice)] = [
        ("claude-fable-5-1", ModelPrice(input: 10, output: 50, cacheRead: 0.25)),
        ("claude-mythos-5-1", ModelPrice(input: 10, output: 50, cacheRead: 0.25)),
        ("claude-fable-5", ModelPrice(input: 10, output: 50, cacheRead: 1)),
        ("claude-mythos-5", ModelPrice(input: 10, output: 50, cacheRead: 1)),
        ("claude-opus-5-5", ModelPrice(input: 4, output: 20, cacheRead: 0.20)),
        ("claude-opus-5", ModelPrice(input: 5, output: 25)),
        ("claude-opus-4-8", ModelPrice(input: 5, output: 25)),
        ("claude-opus-4-7", ModelPrice(input: 5, output: 25)),
        ("claude-opus-4-6", ModelPrice(input: 5, output: 25)),
        ("claude-sonnet-5-5", ModelPrice(input: 2, output: 10, cacheRead: 0.20)),
        ("claude-sonnet-5", ModelPrice(input: 2, output: 10)),
        ("claude-sonnet-4-6", ModelPrice(input: 3, output: 15)),
        ("claude-haiku-5-5", ModelPrice(input: 0.10, output: 0.50, longPrompt: (100_000, 0.50, 2.50))),
        ("claude-haiku-4-5", ModelPrice(input: 1, output: 5, contextWindow: 200_000)),
    ].sorted { $0.prefix.count > $1.prefix.count }

    public static func price(for model: String) -> ModelPrice? {
        table.first { model.hasPrefix($0.prefix) }?.price
    }
}
