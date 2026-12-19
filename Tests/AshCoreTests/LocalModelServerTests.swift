import Foundation
import Network
import Testing
@testable import AshCore

@Suite struct LocalModelServerTests {
    /// `count_tokens` answers without loading a model.
    private func countTokens(_ base: String, headers: [String: String] = [:]) async throws -> Int {
        var request = URLRequest(url: try #require(URL(string: base + "/v1/messages/count_tokens")), timeoutInterval: 5)
        request.httpMethod = "POST"
        request.httpBody = Data(repeating: 0x20, count: 200_000)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (_, response) = try await URLSession.shared.data(for: request)
        return try #require(response as? HTTPURLResponse).statusCode
    }

    @Test func answersOnLoopbackOnly() async throws {
        let server = LocalModelServer()
        try await server.start(port: 0)
        let base = await server.baseURL
        #expect(try await countTokens(base) == 200)
        #expect(try await countTokens(base, headers: ["Origin": "https://example.com"]) == 403)

        let port = try #require(URL(string: base)?.port)
        for (_, address) in RemoteAuth.ipv4Addresses {
            await #expect(throws: URLError.self) { try await countTokens("http://\(address):\(port)") }
        }
        await server.stop()
    }

    @Test(arguments: [
        ([:], true),
        (["host": "127.0.0.1:11435"], true),
        (["host": "localhost:11435", "origin": "http://localhost:3000"], true),
        (["host": "127.0.0.1:11435", "origin": "https://example.com"], false),
        (["host": "127.0.0.1:11435", "origin": "null"], false),
        (["host": "rebound.example.com:11435"], false),
        (["host": "localhost.example.com"], false),
    ] as [([String: String], Bool)])
    func refusesWebPages(headers: [String: String], allowed: Bool) {
        #expect(LocalModelServer.isLocal(HTTPRequest(method: "POST", path: "/v1/messages", headers: headers)) == allowed)
    }

    @Test(arguments: ["-1", "abc", "\(LocalModelServer.maxBodyBytes + 1)"])
    func refusesBadLengths(length: String) {
        let raw = Data("POST /v1/messages HTTP/1.1\r\nContent-Length: \(length)\r\n\r\n".utf8)
        #expect(HTTPRequest.parse(raw, maxBodyBytes: LocalModelServer.maxBodyBytes) == .invalid)
    }
}
