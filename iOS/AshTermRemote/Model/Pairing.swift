import Foundation
import Security

/// Where the paired Mac is and the token that lets this phone control it.
struct Pairing: Equatable, Sendable {
    var baseURL: URL
    var token: String

    /// Reads a pairing link as ashTerm shows it in Settings → Remote: `http://mwork.local:47321/#token=…`.
    /// The token may also come as `?token=`. Anything else is not a pairing link.
    init?(link: String) {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        let fromFragment = components.fragment.flatMap(Self.token(inFragment:))
        let fromQuery = components.queryItems?.first(where: { $0.name == "token" })?.value
        guard let token = fromFragment ?? fromQuery, Self.isValidToken(token) else { return nil }
        components.path = ""
        components.query = nil
        components.fragment = nil
        guard let base = components.url else { return nil }
        self.baseURL = base
        self.token = token
    }

    init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    /// The host the phone talks to, e.g. `mwork.local:47321`.
    var displayHost: String {
        guard let host = baseURL.host() else { return baseURL.absoluteString }
        return baseURL.port.map { "\(host):\($0)" } ?? host
    }

    private static func token(inFragment fragment: String) -> String? {
        for part in fragment.split(separator: "&") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2, pair[0] == "token" { return String(pair[1]) }
        }
        return nil
    }

    /// URL-safe base64, as ashTerm makes it; at least 16 characters so a stray link does not pass.
    static func isValidToken(_ token: String) -> Bool {
        token.count >= 16 && token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

/// Keeps the pairing in the Keychain, so the token never sits in plain preferences or backups.
enum PairingStore {
    private static let service = "com.mbx.ashterm.remote"
    private static let account = "pairing"

    static func load() -> Pairing? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              let url = URL(string: stored.baseURL)
        else { return nil }
        return Pairing(baseURL: url, token: stored.token)
    }

    @discardableResult
    static func save(_ pairing: Pairing) -> Bool {
        clear()
        guard let data = try? JSONEncoder().encode(Stored(baseURL: pairing.baseURL.absoluteString, token: pairing.token))
        else { return false }
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private struct Stored: Codable {
        let baseURL: String
        let token: String
    }
}
