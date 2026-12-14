import Foundation

/// How a Claude Code instance is paid for: by subscription (Pro/Max/Team login) or per token through the API.
///
/// Token cost only means something for `api`; on a subscription the price at API rates is not a bill.
public enum ClaudeBilling: String, Sendable, Equatable {
    case api
    case subscription
    /// A model on this machine (Ollama, LM Studio): nothing to pay.
    case local

    /// Environment variables that make Claude Code bill per token even when a subscription login exists.
    static let apiEnvironmentKeys = [
        "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN",
        "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
    ]

    /// - Parameters:
    ///   - environment: the agent process's environment, if readable.
    ///   - configDirectory: what `ClaudeCode.configDirectory` returned for it.
    public static func detect(environment: [String: String]?, configDirectory: URL,
                              home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeBilling {
        if let environment, let base = environment["ANTHROPIC_BASE_URL"], isLocal(base) { return .local }
        if let environment, apiEnvironmentKeys.contains(where: { !(environment[$0] ?? "").isEmpty }) { return .api }
        if hasKey("apiKeyHelper", in: configDirectory.appendingPathComponent("settings.json")) { return .api }
        // With a custom config directory the login state sits inside it, otherwise in ~/.claude.json.
        let custom = environment?["CLAUDE_CONFIG_DIR"].map { !$0.isEmpty } ?? false
        let state = custom ? configDirectory.appendingPathComponent(".claude.json") : home.appendingPathComponent(".claude.json")
        return hasKey("oauthAccount", in: state) ? .subscription : .api
    }

    static func isLocal(_ address: String) -> Bool {
        guard let host = URL(string: address)?.host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "0.0.0.0"].contains(host) || host.hasSuffix(".local")
    }

    private static func hasKey(_ key: String, in url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        guard let value = object[key] else { return false }
        return !(value is NSNull)
    }
}
