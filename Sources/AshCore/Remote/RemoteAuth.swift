import Foundation
import SystemConfiguration

/// The secret a phone presents to control ashTerm, and the addresses it can reach the Mac at.
public enum RemoteAuth {
    public static let defaultPort: UInt16 = 47_321

    /// 32 random bytes, URL-safe base64: long enough that guessing it is out of the question.
    public static func newToken() -> String {
        // The system generator is cryptographically secure and, unlike SecRandomCopyBytes, cannot fail.
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Compares in constant time, so the answer time does not tell how much of a guess was right.
    public static func matches(_ candidate: String?, token: String) -> Bool {
        guard let candidate, !token.isEmpty else { return false }
        let a = Array(candidate.utf8), b = Array(token.utf8)
        var difference = UInt8(a.count == b.count ? 0 : 1)
        for index in 0..<b.count {
            difference |= (index < a.count ? a[index] : 0) ^ b[index]
        }
        return difference == 0
    }

    /// The token of a request: `Authorization: Bearer …`. Never the query, which ends up in logs and history.
    public static func token(of request: HTTPRequest) -> String? {
        guard let header = request.headers["authorization"], header.lowercased().hasPrefix("bearer ") else { return nil }
        return String(header.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespaces)
    }

    /// The Mac's Bonjour name, e.g. `mwork.local`; phones on the same network resolve it.
    public static var localHostName: String? {
        guard let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty else { return nil }
        return name + ".local"
    }

    /// IPv4 addresses of the active network interfaces, for phones that do not resolve `.local`,
    /// and for VPNs such as Tailscale (100.x addresses) that reach the Mac from outside.
    public static var ipv4Addresses: [(interface: String, address: String)] {
        var result: [(String, String)] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard !text.hasPrefix("169.254.") else { continue }
            result.append((String(cString: entry.ifa_name), text))
        }
        return result
    }

    /// The link a phone opens: the token rides in the fragment, which browsers never send to a server
    /// or keep in logs; the page moves it to its own storage and clears the address bar.
    public static func pairingURL(host: String, port: UInt16, token: String) -> String {
        "http://\(host):\(port)/#token=\(token)"
    }
}

/// Refuses an address after too many wrong tokens, so a token cannot be guessed by trying.
public struct RemoteLockout: Sendable {
    public let limit: Int
    public let window: TimeInterval
    private var failures: [String: [Date]] = [:]

    public init(limit: Int = 10, window: TimeInterval = 600) {
        self.limit = limit
        self.window = window
    }

    public func isLocked(_ address: String, now: Date = Date()) -> Bool {
        (failures[address] ?? []).filter { now.timeIntervalSince($0) < window }.count >= limit
    }

    public mutating func recordFailure(_ address: String, now: Date = Date()) {
        var recent = (failures[address] ?? []).filter { now.timeIntervalSince($0) < window }
        recent.append(now)
        failures[address] = recent
    }

    public mutating func reset() { failures = [:] }
}
