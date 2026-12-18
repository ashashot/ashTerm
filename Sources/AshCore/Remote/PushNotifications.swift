import CryptoKit
import Foundation

/// A phone that asked for notifications, as it registers itself with `POST /api/push`.
public struct PushDevice: Codable, Equatable, Sendable {
    public enum Environment: String, Codable, Sendable {
        /// Builds installed from Xcode.
        case sandbox
        case production

        var host: String {
            switch self {
            case .sandbox: "api.sandbox.push.apple.com"
            case .production: "api.push.apple.com"
            }
        }
    }

    public let token: String
    public let environment: Environment

    public init(token: String, environment: Environment) {
        self.token = token
        self.environment = environment
    }

    /// The token becomes part of a URL path, so nothing but hex may pass.
    public var isValid: Bool {
        (64...200).contains(token.utf8.count) && token.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0)
        }
    }
}

/// An APNs signing key as Apple hands it out: `AuthKey_<key ID>.p8`.
public struct PushKey: Codable, Equatable, Sendable {
    public enum Failure: Error, Equatable {
        case fileName
        case contents
    }

    /// The app that receives the notifications and the team that owns it; a key of another team cannot reach it.
    public static let topic = "com.mbx.ashterm.remote"
    public static let teamID = "FK4KSS322U"

    public let id: String
    let pem: String

    public init(fileName: String, pem: String) throws(Failure) {
        guard let match = fileName.wholeMatch(of: /AuthKey_([A-Z0-9]{10}).*\.p8/) else { throw .fileName }
        guard (try? P256.Signing.PrivateKey(pemRepresentation: pem)) != nil else { throw .contents }
        id = String(match.1)
        self.pem = pem
    }

    /// The provider token APNs expects: a JWT signed with ES256.
    func providerToken(at date: Date) throws -> String {
        let header = Data(#"{"alg":"ES256","kid":"\#(id)"}"#.utf8)
        let claims = Data(#"{"iss":"\#(Self.teamID)","iat":\#(Int(date.timeIntervalSince1970))}"#.utf8)
        let unsigned = Self.base64URL(header) + "." + Self.base64URL(claims)
        let signature = try P256.Signing.PrivateKey(pemRepresentation: pem).signature(for: Data(unsigned.utf8))
        return unsigned + "." + Self.base64URL(signature.rawRepresentation)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public enum PushResult: Equatable, Sendable {
    case delivered
    /// The phone removed the app or got another token: forget this one.
    case unregistered
    case failed(String)

    init(status: Int, body: Data) {
        struct Reason: Decodable { let reason: String }
        let reason = (try? JSONDecoder().decode(Reason.self, from: body))?.reason
        switch (status, reason) {
        case (200, _): self = .delivered
        case (410, _), (400, "BadDeviceToken"): self = .unregistered
        default: self = .failed(reason ?? "HTTP \(status)")
        }
    }
}

/// Sends notifications straight from this Mac to Apple's push service.
public actor PushSender {
    private let session: URLSession
    private var signed: (key: PushKey, token: String, date: Date)?

    public init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
    }

    public func send(_ event: RemoteNotifications.Event, to device: PushDevice, key: PushKey) async -> PushResult {
        do {
            let request = try Self.request(event, to: device, providerToken: providerToken(key, at: Date()), now: Date())
            let (data, response) = try await session.data(for: request)
            return PushResult(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// APNs rejects tokens older than an hour and ones renewed more often than every 20 minutes.
    func providerToken(_ key: PushKey, at date: Date) throws -> String {
        if let signed, signed.key == key, (0..<40 * 60).contains(date.timeIntervalSince(signed.date)) {
            return signed.token
        }
        let token = try key.providerToken(at: date)
        signed = (key, token, date)
        return token
    }

    static func request(_ event: RemoteNotifications.Event, to device: PushDevice, providerToken: String,
                        now: Date) throws -> URLRequest {
        struct Payload: Encodable {
            struct APS: Encodable {
                struct Alert: Encodable { let title, body: String }
                let alert: Alert
                let sound = "default"
            }
            let aps: APS
            let target: NotificationTarget?
        }
        guard device.isValid, let url = URL(string: "https://\(device.environment.host)/3/device/\(device.token)")
        else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(
            Payload(aps: .init(alert: .init(title: String(event.title.prefix(200)), body: String(event.body.prefix(400)))),
                    target: event.target))
        request.setValue("bearer " + providerToken, forHTTPHeaderField: "authorization")
        request.setValue(PushKey.topic, forHTTPHeaderField: "apns-topic")
        request.setValue("alert", forHTTPHeaderField: "apns-push-type")
        request.setValue("10", forHTTPHeaderField: "apns-priority")
        request.setValue(event.id, forHTTPHeaderField: "apns-collapse-id")
        // A phone that is off for a day does not need yesterday's status changes.
        request.setValue(String(Int(now.timeIntervalSince1970) + 86_400), forHTTPHeaderField: "apns-expiration")
        return request
    }
}
