import Foundation

/// The local domains a Caddy on this Mac serves, such as `https://shop.local`, by the port behind them.
/// They come from Caddy's admin API, so there is nothing to set up in ashTerm.
public enum LocalDomains {
    /// Caddy's standard admin port, and the one a second Caddy next to it usually takes.
    public static let adminPorts = [2019, 2020]

    /// Asks every Caddy that answers. Empty without one: its domains do not open then either.
    public static func load() async -> [Int: URL] {
        var domains: [Int: URL] = [:]
        for port in adminPorts {
            guard let url = URL(string: "http://localhost:\(port)/config/apps/http/servers") else { continue }
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1)
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            domains.merge(parse(data)) { first, _ in first }
        }
        return domains
    }

    /// Reads Caddy's `apps/http/servers`. The first domain of a port wins, HTTPS before HTTP.
    static func parse(_ data: Data) -> [Int: URL] {
        guard let servers = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var secure: [Int: URL] = [:], plain: [Int: URL] = [:]
        for name in servers.keys.sorted() {
            guard let server = servers[name] as? [String: Any] else { continue }
            let listen = server["listen"] as? [String] ?? []
            let routes = server["routes"] as? [[String: Any]] ?? []
            // On any other port the address would need a port of its own.
            if listen.contains(where: { $0.hasSuffix(":443") }) {
                collect(routes, scheme: "https", into: &secure)
            } else if listen.contains(where: { $0.hasSuffix(":80") }) {
                collect(routes, scheme: "http", into: &plain)
            }
        }
        return secure.merging(plain) { first, _ in first }
    }

    private static func collect(_ routes: [[String: Any]], scheme: String, into domains: inout [Int: URL]) {
        for route in routes {
            let hosts = matchers(of: route).flatMap { $0["host"] as? [String] ?? [] }
            guard let host = hosts.first(where: { !$0.contains("*") && !$0.contains("{") }),
                  let url = URL(string: "\(scheme)://\(host)") else { continue }
            for port in proxiedPorts(route) where domains[port] == nil { domains[port] = url }
        }
    }

    /// Ports of this Mac that the route passes whole requests to.
    private static func proxiedPorts(_ route: [String: Any]) -> [Int] {
        // Only a part of the site is behind such a route, so the domain does not open that service.
        guard !matchers(of: route).contains(where: { $0["path"] != nil || $0["path_regexp"] != nil }) else { return [] }
        return (route["handle"] as? [[String: Any]] ?? []).flatMap { handler -> [Int] in
            switch handler["handler"] as? String {
            case "subroute":
                (handler["routes"] as? [[String: Any]] ?? []).flatMap(proxiedPorts)
            case "reverse_proxy":
                (handler["upstreams"] as? [[String: Any]] ?? []).compactMap { ($0["dial"] as? String).flatMap(localPort) }
            default: []
            }
        }
    }

    private static func matchers(of route: [String: Any]) -> [[String: Any]] { route["match"] as? [[String: Any]] ?? [] }

    /// `localhost:3000` → 3000; nil for another machine or a socket.
    private static func localPort(_ dial: String) -> Int? {
        guard let colon = dial.lastIndex(of: ":"),
              ["localhost", "127.0.0.1", "[::1]"].contains(dial[..<colon]) else { return nil }
        return Int(dial[dial.index(after: colon)...])
    }
}
