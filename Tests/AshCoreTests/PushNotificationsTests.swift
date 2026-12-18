import CryptoKit
import Foundation
import Testing
@testable import AshCore

@Suite struct PushNotificationsTests {
    private let signing = P256.Signing.PrivateKey()
    private let device = PushDevice(token: String(repeating: "a1", count: 32), environment: .sandbox)

    private func makeKey() throws -> PushKey {
        try PushKey(fileName: "AuthKey_ABCDE12345.p8", pem: signing.pemRepresentation)
    }

    @Test func readsTheKeyIDFromAppleFileName() throws {
        #expect(try makeKey().id == "ABCDE12345")
        #expect(try PushKey(fileName: "AuthKey_ABCDE12345 (1).p8", pem: signing.pemRepresentation).id == "ABCDE12345")
        #expect(throws: PushKey.Failure.fileName) { try PushKey(fileName: "key.p8", pem: signing.pemRepresentation) }
        #expect(throws: PushKey.Failure.contents) { try PushKey(fileName: "AuthKey_ABCDE12345.p8", pem: "nope") }
    }

    @Test func signsAVerifiableProviderToken() throws {
        let parts = try makeKey().providerToken(at: Date(timeIntervalSince1970: 1_800_000_000)).split(separator: ".").map(String.init)
        try #require(parts.count == 3)
        func decode(_ text: String) throws -> Data {
            let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            return try #require(Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4)))
        }
        #expect(String(decoding: try decode(parts[0]), as: UTF8.self) == #"{"alg":"ES256","kid":"ABCDE12345"}"#)
        #expect(String(decoding: try decode(parts[1]), as: UTF8.self) == #"{"iss":"FK4KSS322U","iat":1800000000}"#)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: try decode(parts[2]))
        #expect(signing.publicKey.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8)))
    }

    @Test func reusesTheProviderTokenUntilItAges() async throws {
        let sender = PushSender(), key = try makeKey(), start = Date()
        let first = try await sender.providerToken(key, at: start)
        #expect(try await sender.providerToken(key, at: start + 39 * 60) == first)
        #expect(try await sender.providerToken(key, at: start + 41 * 60) != first)
    }

    @Test func buildsTheRequestForTheDeviceEnvironment() throws {
        let event = RemoteNotifications.Event(id: "run:7", title: "Task completed", body: "Ship \"it\"")
        let now = Date(timeIntervalSince1970: 1_000)
        let request = try PushSender.request(event, to: device, providerToken: "jwt", now: now)
        #expect(request.url?.absoluteString == "https://api.sandbox.push.apple.com/3/device/" + device.token)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "authorization") == "bearer jwt")
        #expect(request.value(forHTTPHeaderField: "apns-topic") == "com.mbx.ashterm.remote")
        #expect(request.value(forHTTPHeaderField: "apns-collapse-id") == "run:7")
        #expect(request.value(forHTTPHeaderField: "apns-expiration") == "87400")
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        #expect(body["aps"]?["alert"] as? [String: String] == ["title": "Task completed", "body": "Ship \"it\""])

        let chat = RemoteNotifications.Event(id: "run:8", title: "Dev", body: "Done", target: .chat("/p"))
        let chatData = try #require(try PushSender.request(chat, to: device, providerToken: "jwt", now: now).httpBody)
        let payload = try #require(try JSONSerialization.jsonObject(with: chatData) as? [String: Any])
        #expect(NotificationTarget(userInfo: payload["target"]) == .chat("/p"))

        let released = PushDevice(token: device.token, environment: .production)
        #expect(try PushSender.request(event, to: released, providerToken: "jwt", now: now).url?.host() == "api.push.apple.com")
    }

    @Test(arguments: ["", "abc", String(repeating: "../x", count: 20), String(repeating: "a", count: 201)])
    func refusesWhatIsNotADeviceToken(_ token: String) {
        let bad = PushDevice(token: token, environment: .sandbox)
        #expect(!bad.isValid)
        #expect(throws: URLError.self) {
            try PushSender.request(.init(id: "1", title: "", body: ""), to: bad, providerToken: "", now: Date())
        }
    }

    @Test func readsTheAnswerOfTheService() {
        #expect(PushResult(status: 200, body: Data()) == .delivered)
        #expect(PushResult(status: 410, body: Data(#"{"reason":"Unregistered"}"#.utf8)) == .unregistered)
        #expect(PushResult(status: 400, body: Data(#"{"reason":"BadDeviceToken"}"#.utf8)) == .unregistered)
        #expect(PushResult(status: 403, body: Data(#"{"reason":"InvalidProviderToken"}"#.utf8)) == .failed("InvalidProviderToken"))
        #expect(PushResult(status: 500, body: Data()) == .failed("HTTP 500"))
    }
}
