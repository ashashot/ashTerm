import Foundation
import Testing
@testable import AshCore

@Suite struct RemoteTests {
    @Test func parsesRequestWithQueryAndBody() {
        let raw = "POST /api/chat?project=%2FUsers%2Fme%2Fapp HTTP/1.1\r\nHost: mac.local\r\nAuthorization: Bearer abc\r\nContent-Length: 11\r\n\r\n{\"text\":1}\n"
        guard case .complete(let request) = HTTPRequest.parse(Data(raw.utf8)) else {
            Issue.record("not parsed")
            return
        }
        #expect(request.method == "POST")
        #expect(request.path == "/api/chat")
        #expect(request.query["project"] == "/Users/me/app")
        #expect(request.headers["authorization"] == "Bearer abc")
        #expect(request.body.count == 11)
        #expect(RemoteAuth.token(of: request) == "abc")
    }

    @Test func waitsForTheWholeBody() {
        let raw = "POST /api/chat HTTP/1.1\r\nContent-Length: 10\r\n\r\n{\"a\":"
        #expect(HTTPRequest.parse(Data(raw.utf8)) == .incomplete)
        #expect(HTTPRequest.parse(Data("GET / HTTP/1.1\r\nHost: x".utf8)) == .incomplete)
    }

    @Test func refusesGarbageAndHugeBodies() {
        #expect(HTTPRequest.parse(Data("hello\r\n\r\n".utf8)) == .invalid)
        let huge = "POST / HTTP/1.1\r\nContent-Length: \(HTTPRequest.maxBodyBytes + 1)\r\n\r\n"
        #expect(HTTPRequest.parse(Data(huge.utf8)) == .invalid)
    }

    @Test func tokensAreRandomAndCompared() {
        let token = RemoteAuth.newToken()
        #expect(token.count >= 43)
        #expect(token != RemoteAuth.newToken())
        #expect(!token.contains("/") && !token.contains("+") && !token.contains("="))
        #expect(RemoteAuth.matches(token, token: token))
        #expect(!RemoteAuth.matches(String(token.dropLast()), token: token))
        #expect(!RemoteAuth.matches(token + "x", token: token))
        #expect(!RemoteAuth.matches(nil, token: token))
        #expect(!RemoteAuth.matches("", token: ""))
    }

    @Test func locksOutAfterTooManyWrongTokens() {
        var lockout = RemoteLockout(limit: 3, window: 60)
        let start = Date()
        for _ in 0..<3 { lockout.recordFailure("10.0.0.5", now: start) }
        #expect(lockout.isLocked("10.0.0.5", now: start))
        #expect(!lockout.isLocked("10.0.0.6", now: start))
        #expect(!lockout.isLocked("10.0.0.5", now: start.addingTimeInterval(61)))
    }

    @Test func responseCarriesLengthAndClosesConnection() {
        let text = String(decoding: HTTPResponse.text("hi").serialized, as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Length: 2\r\n"))
        #expect(text.contains("Connection: close\r\n"))
        #expect(text.hasSuffix("\r\n\r\nhi"))
    }

    @Test func pairingLinkKeepsTokenInFragment() {
        #expect(RemoteAuth.pairingURL(host: "mac.local", port: 47321, token: "t0k") == "http://mac.local:47321/#token=t0k")
    }
}

@Suite struct HTTPServerTests {
    @MainActor @Test func answersOverTheNetwork() async throws {
        let server = HTTPServer { request in
            .json(["path": request.path, "body": String(decoding: request.body, as: UTF8.self)])
        }
        let ready = AsyncStream<UInt16> { continuation in
            server.onStateChange = { state in
                if case .ready(let port) = state { continuation.yield(port); continuation.finish() }
            }
        }
        try server.start(port: 0, serviceName: "ashTerm tests")
        defer { server.stop() }
        var iterator = ready.makeAsyncIterator()
        let port = try #require(await iterator.next())

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/echo")!)
        request.httpMethod = "POST"
        request.httpBody = Data("{\"x\":1}".utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let decoded = try JSONDecoder().decode([String: String].self, from: data)
        #expect(decoded == ["path": "/api/echo", "body": "{\"x\":1}"])
    }
}
