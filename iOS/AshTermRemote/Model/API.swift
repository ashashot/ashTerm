import Foundation

/// The JSON ashTerm's remote API answers with (Sources/AshTermApp/Remote/RemoteAccess.swift).
enum API {
    struct NotificationPage: Decodable, Sendable, Equatable {
        let cursor: String
        let events: [NotificationEvent]
    }

    struct NotificationEvent: Decodable, Sendable, Equatable {
        let id: String
        let title: String
        let body: String
        /// Absent when the Mac runs an older ashTerm.
        var target: NotificationTarget?
    }

    /// What a tapped notification opens; the Mac sends it in the feed and in pushes.
    struct NotificationTarget: Codable, Sendable, Hashable {
        /// `task`, `chat`, `project` or `session`; a newer Mac may send more.
        let kind: String
        var project: String?
        var id: String?

        init(kind: String, project: String? = nil, id: String? = nil) {
            self.kind = kind
            self.project = project
            self.id = id
        }

        init?(userInfo: Any?) {
            guard let info = userInfo as? [String: String], let kind = info["kind"] else { return nil }
            self.init(kind: kind, project: info["project"], id: info["id"])
        }

        var userInfo: [String: String] {
            var info = ["kind": kind]
            info["project"] = project
            info["id"] = id
            return info
        }
    }

    /// This phone's address at Apple's push service, for the Mac to send to.
    struct PushDevice: Codable, Sendable, Equatable {
        let token: String
        let environment: String

        init(token: Data) {
            self.token = token.map { String(format: "%02x", $0) }.joined()
            #if DEBUG
            environment = "sandbox"
            #else
            environment = "production"
            #endif
        }
    }

    struct PushStatus: Decodable, Sendable {
        /// Whether the Mac has a key to send with.
        let enabled: Bool
    }

    struct State: Decodable, Sendable, Equatable {
        let mac: String
        let allowsTyping: Bool
        let projects: [Project]
        let approvals: [Approval]
        let sessions: [Session]
    }

    struct Project: Decodable, Sendable, Equatable, Identifiable, Hashable {
        var id: String { path }
        let path: String
        let name: String
        let rooms: [Room]
        let agents: [Agent]
        let lastMessage: Message?
        let waiting: Int

        var workingCount: Int { agents.filter { $0.activity == "working" }.count }
    }

    struct Room: Decodable, Sendable, Equatable, Identifiable, Hashable {
        let id: String
        let name: String
    }

    struct Agent: Decodable, Sendable, Equatable, Identifiable, Hashable {
        let id: String
        let name: String
        let title: String
        let roomID: String
        let activity: String
        let sessionID: String?

        /// The agent's program runs now, so it can take a task.
        var isRunning: Bool { ["working", "ready", "needs you"].contains(activity) }
    }

    struct Approval: Decodable, Sendable, Equatable, Identifiable {
        var id: String { sessionID }
        let sessionID: String
        let title: String
        let question: String?
        let project: String?
        let room: String?
        let since: Date
        let canAnswer: Bool
    }

    struct Session: Decodable, Sendable, Equatable, Identifiable, Hashable {
        let id: String
        let title: String
        let detail: String?
        let status: String?
        let directory: String
    }

    struct Message: Decodable, Sendable, Equatable, Identifiable, Hashable {
        let id: String
        let date: Date
        let from: String
        let mine: Bool
        let to: [String]
        let text: String
        let status: String?
    }

    /// The account limits ashTerm shows in its sidebar.
    struct Limits: Decodable, Sendable, Equatable {
        let providers: [Provider]

        struct Provider: Decodable, Sendable, Equatable, Identifiable {
            var id: String { name }
            let name: String
            let hint: String
            let updatedAt: Date?
            let windows: [Window]
        }

        struct Window: Decodable, Sendable, Equatable {
            enum Level: Sendable { case low, medium, high }

            let label: String
            /// Percent left, 0–100.
            let remaining: Double
            let resetsAt: Date?

            /// The same thresholds as the Mac's sidebar.
            var level: Level {
                switch remaining {
                case ..<20: .low
                case ..<50: .medium
                default: .high
                }
            }
        }
    }

    struct ProjectTask: Decodable, Identifiable, Equatable, Sendable {
        struct Revision: Decodable, Equatable, Sendable {
            let previousResult: String?
            let request: String
        }

        let id: String
        let title: String
        let description: String
        let status: String
        let roomID: String?
        let agentID: String?
        let updatedAt: Date
        let result: String?
        let revisions: [Revision]?
        var createdAt: Date?
        var completedAt: Date?

        /// The same order as on the Mac: open tasks, the newest on top, then done ones, the last closed on top.
        static func precedes(_ a: ProjectTask, _ b: ProjectTask) -> Bool {
            if (a.status == "done") != (b.status == "done") { return b.status == "done" }
            func date(_ task: ProjectTask) -> Date {
                (task.status == "done" ? task.completedAt : task.createdAt) ?? task.updatedAt
            }
            return date(a) == date(b) ? a.id < b.id : date(a) > date(b)
        }

        var statusLabel: String {
            switch status {
            case "todo": "To Do"
            case "inProgress": "In Progress"
            case "blocked": "Blocked"
            case "done": "Done"
            default: status
            }
        }
    }

    struct NewTask: Encodable, Sendable {
        let project: String
        let title: String
        let description: String
        let roomID: String?
        let agentID: String?
        /// Keeps the task without an agent until the user picks one.
        var staysUnassigned: Bool?
    }

    struct Chat: Decodable, Sendable, Equatable {
        let project: String
        let messages: [Message]
    }

    struct Screen: Decodable, Sendable, Equatable {
        let id: String
        let title: String
        let text: String
        let canType: Bool
    }

    struct SendRequest: Encodable, Sendable {
        let project: String
        /// Empty for everybody, `room:<id>` or `agent:<id>`.
        let to: String
        let text: String
        var audio: Data? = nil
    }

    struct ApprovalRequest: Encodable, Sendable {
        let sessionID: String
        let approve: Bool
    }

    struct InputRequest: Encodable, Sendable {
        let id: String
        let text: String?
        let key: String?
        var audio: Data? = nil
    }

    /// Named keys the session screen can press; the server maps them to terminal bytes.
    static let keys: [(label: String, key: String)] = [
        ("Esc", "esc"), ("↑", "up"), ("↓", "down"), ("←", "left"), ("→", "right"), ("⏎", "enter"),
        ("Tab", "tab"), ("⇧Tab", "shift-tab"), ("^C", "ctrl-c"), ("1", "1"), ("2", "2"), ("3", "3"),
        ("y", "y"), ("n", "n"),
    ]
}

/// Advances a paired Mac's feed once, even if another polling task requested the same page.
struct NotificationCursor {
    private(set) var value: String?

    mutating func accept(_ page: API.NotificationPage, requestedAfter cursor: String?) -> [API.NotificationEvent] {
        guard value == cursor, page.cursor != value else { return [] }
        value = page.cursor
        guard cursor != nil else { return [] }
        return page.events
    }
}

enum APIError: LocalizedError, Equatable {
    /// The Mac no longer accepts the token: its token was regenerated.
    case notPaired
    /// Ten wrong tokens from this address: the Mac refuses it for a while.
    case lockedOut
    case offline(String)
    case server(Int, String)

    var errorDescription: String? {
        switch self {
        case .notPaired: "This phone is no longer paired. Scan the QR code again."
        case .lockedOut: "Too many wrong tokens. Try again in a few minutes."
        case let .offline(reason): reason
        case let .server(_, message): message
        }
    }
}

/// Talks to the paired Mac: every call carries the token as a bearer header.
struct APIClient: Sendable {
    let pairing: Pairing
    /// Shown on the Mac in Settings → Remote → Devices: ashTerm looks for "iPhone" or "iPad" in it.
    var device = "iPhone"
    var session: URLSession = .shared

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = APIClient.parseDate(text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(text)"))
        }
        return decoder
    }()

    static func parseDate(_ text: String) -> Date? {
        let plain = Date.ISO8601FormatStyle()
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? plain.parse(text)) ?? (try? fractional.parse(text))
    }

    func state() async throws -> API.State {
        try await get("/api/state")
    }

    func notifications(after cursor: String?) async throws -> API.NotificationPage {
        try await get("/api/notifications", query: cursor.map { ["cursor": $0] } ?? [:])
    }

    func registerPush(_ device: API.PushDevice) async throws -> API.PushStatus {
        try await post("/api/push", body: device)
    }

    func unregisterPush(_ device: API.PushDevice) async throws {
        _ = try await perform(makeRequest("/api/push/remove", query: [:], body: try Self.encoder.encode(device)))
    }

    func limits() async throws -> API.Limits {
        try await get("/api/limits")
    }

    func tasks(project: String) async throws -> [API.ProjectTask] {
        try await get("/api/tasks", query: ["project": project])
    }

    func createTask(_ request: API.NewTask) async throws -> String {
        struct Created: Decodable { let id: String }
        let response: Created = try await post("/api/tasks", body: request)
        return response.id
    }

    func chat(project: String) async throws -> API.Chat {
        try await get("/api/chat", query: ["project": project])
    }

    func send(_ request: API.SendRequest) async throws -> API.Chat {
        try await post("/api/chat", body: request)
    }

    func answer(_ request: API.ApprovalRequest) async throws -> API.State {
        try await post("/api/approval", body: request)
    }

    func screen(id: String) async throws -> API.Screen {
        try await get("/api/session", query: ["id": id])
    }

    func input(_ request: API.InputRequest) async throws {
        _ = try await perform(makeRequest("/api/session/input", query: [:], body: try Self.encoder.encode(request)))
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return encoder
    }

    // MARK: Plumbing

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        let data = try await perform(makeRequest(path, query: query, body: nil))
        return try Self.decoder.decode(T.self, from: data)
    }

    private func post<T: Decodable>(_ path: String, body: some Encodable) async throws -> T {
        let data = try await perform(makeRequest(path, query: [:], body: try Self.encoder.encode(body)))
        return try Self.decoder.decode(T.self, from: data)
    }

    func makeRequest(_ path: String, query: [String: String], body: Data?) -> URLRequest {
        var components = URLComponents(url: pairing.baseURL, resolvingAgainstBaseURL: false)!
        components.path = path
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!, timeoutInterval: 8)
        request.setValue("Bearer \(pairing.token)", forHTTPHeaderField: "Authorization")
        request.setValue("ashTerm Remote (\(device))", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.offline("Can't reach \(pairing.displayHost). Is ashTerm open and the phone on the same network?")
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.offline("No answer from the Mac") }
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw APIError.notPaired
        case 429: throw APIError.lockedOut
        default: throw APIError.server(http.statusCode, Self.errorMessage(in: data) ?? "Error \(http.statusCode)")
        }
    }

    static func errorMessage(in data: Data) -> String? {
        struct Body: Decodable { let error: String }
        return (try? JSONDecoder().decode(Body.self, from: data))?.error
    }
}
