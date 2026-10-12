/// Token counts as reported by the Claude API `usage` object.
public struct TokenUsage: Sendable, Hashable {
    public var input = 0
    public var output = 0
    public var cacheRead = 0
    public var cacheWrite5m = 0
    public var cacheWrite1h = 0

    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite5m: Int = 0, cacheWrite1h: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
    }

    public var cacheWrite: Int { cacheWrite5m + cacheWrite1h }
    /// Everything the model read for a request: what fills the context window.
    public var prompt: Int { input + cacheRead + cacheWrite }
    public var total: Int { prompt + output }

    public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: lhs.input + rhs.input,
            output: lhs.output + rhs.output,
            cacheRead: lhs.cacheRead + rhs.cacheRead,
            cacheWrite5m: lhs.cacheWrite5m + rhs.cacheWrite5m,
            cacheWrite1h: lhs.cacheWrite1h + rhs.cacheWrite1h
        )
    }

    public static func - (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: lhs.input - rhs.input,
            output: lhs.output - rhs.output,
            cacheRead: lhs.cacheRead - rhs.cacheRead,
            cacheWrite5m: lhs.cacheWrite5m - rhs.cacheWrite5m,
            cacheWrite1h: lhs.cacheWrite1h - rhs.cacheWrite1h
        )
    }

    public static func += (lhs: inout TokenUsage, rhs: TokenUsage) { lhs = lhs + rhs }
    public static func -= (lhs: inout TokenUsage, rhs: TokenUsage) { lhs = lhs - rhs }
}
