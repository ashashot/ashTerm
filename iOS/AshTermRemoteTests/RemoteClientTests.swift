import AVFoundation
import Foundation
import Testing
@testable import ashTerm_Remote

@Suite("Pairing links")
struct PairingTests {
    let token = "AbCdEfGhIjKlMnOpQrStUvWxYz0123456789-_AbCdE"

    @Test func readsTheLinkAshTermShows() throws {
        let pairing = try #require(Pairing(link: "http://mwork.local:47321/#token=\(token)"))
        #expect(pairing.token == token)
        #expect(pairing.baseURL.absoluteString == "http://mwork.local:47321")
        #expect(pairing.displayHost == "mwork.local:47321")
    }

    @Test func readsTokenFromQueryAndTrimsSpaces() throws {
        let pairing = try #require(Pairing(link: "  http://192.168.1.20:47321/?token=\(token)\n"))
        #expect(pairing.token == token)
        #expect(pairing.baseURL.absoluteString == "http://192.168.1.20:47321")
    }

    @Test(arguments: [
        "",
        "hello",
        "http://mwork.local:47321/",
        "http://mwork.local:47321/#token=short",
        "http://mwork.local:47321/#token=has spaces in the token value",
        "ftp://mwork.local:47321/#token=AbCdEfGhIjKlMnOpQrStUvWxYz",
        "http:///#token=AbCdEfGhIjKlMnOpQrStUvWxYz",
    ])
    func rejectsWhatIsNotAPairingLink(_ link: String) {
        #expect(Pairing(link: link) == nil)
    }
}

@Suite("API client")
struct APIClientTests {
    let client = APIClient(pairing: Pairing(baseURL: URL(string: "http://mwork.local:47321")!, token: "secret-token-1234567"))

    @Test func requestsCarryTheBearerToken() {
        let request = client.makeRequest("/api/chat", query: ["project": "/Users/me/My App"], body: nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token-1234567")
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "http://mwork.local:47321/api/chat?project=/Users/me/My%20App")
    }

    @Test func pushTokenIsSentAsHex() throws {
        let device = API.PushDevice(token: Data([0x00, 0x0f, 0xa1, 0xff]))
        #expect(device.token == "000fa1ff")
        #expect(device.environment == "sandbox")
        let json = try JSONSerialization.jsonObject(with: APIClient.encoder.encode(device)) as? [String: String]
        #expect(json == ["token": "000fa1ff", "environment": "sandbox"])
    }

    @Test func pushRegistrationIsRenewedEveryMinute() {
        let device = API.PushDevice(token: Data([0x01]))
        let start = Date(timeIntervalSince1970: 1_000)
        var renewal = PushRenewal()
        #expect(renewal.isDue(for: device, now: start))
        renewal.record(device, now: start)
        #expect(!renewal.isDue(for: device, now: start.addingTimeInterval(59)))
        #expect(renewal.isDue(for: device, now: start.addingTimeInterval(60)))
        #expect(renewal.isDue(for: API.PushDevice(token: Data([0x02])), now: start))
    }

    @Test func readsTheTargetOfANotification() throws {
        let json = #"{"cursor":"m:2","events":[{"id":"m:1","title":"t","body":"b"},"#
            + #"{"id":"m:2","title":"t","body":"b","target":{"kind":"task","project":"/p","id":"ab"}}]}"#
        let page = try JSONDecoder().decode(API.NotificationPage.self, from: Data(json.utf8))
        let target = API.NotificationTarget(kind: "task", project: "/p", id: "ab")
        #expect(page.events.map(\.target) == [nil, target])
        #expect(API.NotificationTarget(userInfo: target.userInfo) == target)
        #expect(API.NotificationTarget(userInfo: nil) == nil)
    }

    @MainActor @Test func aTappedNotificationOpensItsPlace() {
        let navigation = Navigation()
        navigation.open(.init(kind: "task", project: "/p", id: "ab"), waiting: [])
        #expect(navigation.tab == .chats)
        #expect(navigation.projects == [.chat("/p"), .tasks("/p", task: "ab")])
        navigation.open(.init(kind: "chat", project: "/q"), waiting: [])
        #expect(navigation.projects == [.chat("/q")])
        navigation.open(.init(kind: "session", id: "s"), waiting: ["s"])
        #expect(navigation.tab == .approvals)
        #expect(navigation.sessions.isEmpty)
        navigation.open(.init(kind: "session", id: "s"), waiting: [])
        #expect(navigation.tab == .sessions)
        #expect(navigation.sessions == [SessionLink(id: "s")])
        navigation.open(.init(kind: "planet"), waiting: [])
        #expect(navigation.tab == .sessions)
    }

    @Test func postsSendJSON() {
        let request = client.makeRequest("/api/approval", query: [:], body: Data("{}".utf8))
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test func readsServerErrors() {
        #expect(APIClient.errorMessage(in: Data(#"{"error":"session closed"}"#.utf8)) == "session closed")
        #expect(APIClient.errorMessage(in: Data("oops".utf8)) == nil)
    }

    @Test func acceptsEachNotificationPageOnceAcrossReconnects() {
        var cursor = NotificationCursor()
        let baseline = API.NotificationPage(cursor: "mac:0", events: [])
        let event = API.NotificationEvent(id: "mac:1", title: "Task completed", body: "Release build")
        let page = API.NotificationPage(cursor: "mac:1", events: [event])
        #expect(cursor.accept(baseline, requestedAfter: nil).isEmpty)
        #expect(cursor.accept(page, requestedAfter: "mac:0") == [event])
        #expect(cursor.accept(page, requestedAfter: "mac:0").isEmpty)
        #expect(cursor.accept(page, requestedAfter: "mac:1").isEmpty)
        let restart = API.NotificationPage(cursor: "restart:0", events: [])
        #expect(cursor.accept(restart, requestedAfter: "mac:1").isEmpty)
        #expect(cursor.value == "restart:0")
    }

    @Test func readsNotificationsWithThePairedTokenAndOpaqueCursor() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NotificationEndpoint.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = APIClient(pairing: self.client.pairing, session: session)
        let baseline = try await client.notifications(after: nil)
        #expect(baseline.cursor == "mac:0" && baseline.events.isEmpty)
        let page = try await client.notifications(after: baseline.cursor)
        #expect(page.cursor == "mac:1")
        #expect(page.events == [.init(id: "mac:1", title: "Task completed", body: "Release build")])
    }

    @Test func parsesTheDatesAshTermSends() {
        #expect(APIClient.parseDate("2026-12-15T13:26:09Z") != nil)
        #expect(APIClient.parseDate("2026-12-15T13:26:09.123Z") != nil)
        #expect(APIClient.parseDate("yesterday") == nil)
    }

    @Test func readsTheLimitsAshTermSends() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LimitsEndpoint.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = APIClient(pairing: Pairing(baseURL: URL(string: "http://mac.local")!, token: "test-token"),
                               session: session)
        let providers = try await client.limits().providers
        #expect(providers.map(\.name) == ["Claude", "Gemini"])
        #expect(providers.first?.windows.first?.remaining == 75)
        #expect(providers.first?.windows.first?.resetsAt != nil)
        #expect(providers.last?.windows.isEmpty == true && providers.last?.updatedAt == nil)
    }

    @Test(arguments: [(0.0, API.Limits.Window.Level.low), (19.9, .low), (20, .medium), (49.9, .medium), (50, .high)])
    func colorsLimitsLikeTheMac(remaining: Double, level: API.Limits.Window.Level) {
        #expect(API.Limits.Window(label: "5h", remaining: remaining, resetsAt: nil).level == level)
    }

    @Test func decodesTheStatePayload() throws {
        let json = #"""
        {"mac":"mwork","allowsTyping":true,
         "projects":[{"path":"/p","name":"p","rooms":[{"id":"main","name":"Main"}],
           "agents":[{"id":"a1","name":"programmer","title":"Programmer","roomID":"main","activity":"working","sessionID":"s1"}],
           "lastMessage":{"id":"m1","date":"2026-12-15T13:26:09Z","from":"You","mine":true,"to":["programmer"],"text":"hi","status":"Read"},
           "waiting":1}],
         "approvals":[{"sessionID":"s1","title":"Claude","question":"Run tests?","project":"/p","room":"Main","since":"2026-12-15T13:20:00Z","canAnswer":true}],
         "sessions":[{"id":"s1","title":"Claude","detail":null,"status":"needsAttention","directory":"/p"}]}
        """#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(API.State.self, from: Data(json.utf8))
        #expect(state.projects.first?.workingCount == 1)
        #expect(state.approvals.first?.canAnswer == true)
        #expect(state.sessions.first?.detail == nil)
    }
}

@Suite("Views' helpers") @MainActor
struct ViewHelperTests {
    @Test func initials() {
        #expect(Avatar.initials("ashTerm") == "AS")
        #expect(Avatar.initials("--") == "?")
        #expect(Avatar.initials("проект") == "ПР")
    }

    @Test func sessionPills() {
        #expect(SessionRow.pill(for: "needsAttention")?.text == "needs you")
        #expect(SessionRow.pill(for: "working")?.text == "working")
        #expect(SessionRow.pill(for: nil) == nil)
    }

    /// The words the Mac sends for an agent's activity.
    @Test(arguments: [("working", true), ("ready", true), ("needs you", true),
                      ("paused", false), ("exited", false), ("not running", false)])
    func onlyRunningAgentsTakeTasks(activity: String, expected: Bool) {
        let agent = API.Agent(id: "a", name: "a", title: "A", roomID: "main", activity: activity, sessionID: nil)
        #expect(agent.isRunning == expected)
    }

    @Test func recipientLabels() {
        let project = API.Project(
            path: "/p", name: "p",
            rooms: [API.Room(id: "main", name: "Main")],
            agents: [API.Agent(id: "a1", name: "programmer", title: "Programmer", roomID: "main", activity: "ready", sessionID: nil)],
            lastMessage: nil, waiting: 0)
        #expect(RecipientMenu.label(for: "", in: project) == "Everyone")
        #expect(RecipientMenu.label(for: "agent:a1", in: project) == "Programmer · programmer")
        #expect(RecipientMenu.label(for: "room:main", in: project) == "Room “Main”")
        #expect(RecipientMenu.label(for: "agent:gone", in: project) == "Everyone")
    }
}


@Suite("Chat composer")
@MainActor
struct ChatComposerTests {
    @Test func clearsOnlyWhatWasSent() {
        #expect(ChatView.remaining("Run the tests", afterSending: "Run the tests") == "")
        #expect(ChatView.remaining("  Run the tests \n", afterSending: "Run the tests") == "")
        #expect(ChatView.remaining("Run the tests and commit", afterSending: "Run the tests") == "and commit")
        #expect(ChatView.remaining("Something else", afterSending: "Run the tests") == "Something else")
    }
}

@Suite("Voice messages")
@MainActor
struct VoiceInputTests {
    @Test func transcriptPreservesDraftAndStaysOnOneLine() {
        #expect(VoiceInput.appendTranscript("  Привет\nмир ", to: "Draft") == "Draft Привет мир")
        #expect(VoiceInput.appendTranscript("  ", to: "Draft") == "Draft")
        #expect(VoiceInput.appendTranscript("hello", to: "") == "hello")
    }

    @Test func sessionCarriesRawAudioWithoutTextOrKey() throws {
        let audio = Data(repeating: 255, count: 700 * 1024)
        let request = API.InputRequest(id: "session", text: nil, key: nil, audio: audio)
        let body = try APIClient.encoder.encode(request)
        #expect(body.count <= 1024 * 1024)
        let fields = try JSONDecoder().decode([String: String].self, from: body)
        #expect(fields == ["id": "session", "audio": audio.base64EncodedString()])
    }

    @Test func chatPreservesRecipientAndTextRequestsOmitAudio() throws {
        let audio = Data([0, 1, 255])
        var request = API.SendRequest(project: "/p", to: "agent:a", text: "")
        let text = try APIClient.encoder.encode(request)
        #expect(try JSONDecoder().decode([String: String].self, from: text)["audio"] == nil)
        request.audio = audio
        let body = try APIClient.encoder.encode(request)
        let fields = try JSONDecoder().decode([String: String].self, from: body)
        #expect(fields["to"] == "agent:a")
        #expect(fields["audio"] == audio.base64EncodedString())
    }

    @Test func encodedRecordingSurvivesFailedSend() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: VoiceInput.settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 24_000))
            buffer.frameLength = buffer.frameCapacity
            let samples = try #require(buffer.floatChannelData?[0])
            for i in 0..<24_000 { samples[i] = sin(Float(i) * 0.1) }
            for _ in 0..<120 { try file.write(from: buffer) }
        }
        let expected = try Data(contentsOf: url)
        #expect(expected[4..<12].elementsEqual("ftypM4A ".utf8))
        let voice = VoiceInput()
        voice.finishRecording(at: url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(voice.phase == .ready)
        await voice.send { _ in false }
        #expect(voice.phase == .ready)
        var received: Data?
        await voice.send { received = $0; return true }
        #expect(received == expected)
        #expect(voice.phase == .idle)
        #expect(voice.recording == nil)
    }

    @Test func cancelledRecordingCannotSend() async {
        let voice = VoiceInput()
        voice.cancel()
        await voice.send { _ in
            Issue.record("Unexpected upload")
            return false
        }
        #expect(!voice.showsPanel)
    }
}

@Suite("Project tasks")
struct MobileTaskTests {
    @Test func createsAndReadsTasksThroughPairedClient() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TaskEndpoint.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = APIClient(pairing: Pairing(baseURL: URL(string: "http://mac.local")!, token: "test-token"),
                               session: session)
        let request = API.NewTask(project: "/My Project", title: "Check layout", description: "On iPad",
                                  roomID: "main", agentID: "worker")
        let data = try APIClient.encoder.encode(request)
        let fields = try JSONDecoder().decode([String: String].self, from: data)
        #expect(fields == ["project": "/My Project", "title": "Check layout", "description": "On iPad",
                           "roomID": "main", "agentID": "worker"])
        let id = try await client.createTask(request)
        #expect(id == "1234abcd")
        let tasks = try await client.tasks(project: request.project)
        let task = try #require(tasks.first)
        #expect(task.id == id && task.agentID == "worker" && task.roomID == "main")
        #expect(task.statusLabel == "Done" && task.result == "Verified")
        #expect(task.revisions?.last?.request == "Try landscape")
        #expect(tasks.last?.statusLabel == "In Progress" && tasks.last?.agentID == nil)
    }
}

private final class TaskEndpoint: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.path == "/api/tasks",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json: String
        if request.httpMethod == "POST" {
            json = #"{"id":"1234abcd"}"#
        } else if request.httpMethod == "GET", url.query == "project=/My%20Project" {
            json = #"""
            [{"id":"1234abcd","title":"Check layout","description":"On iPad","status":"done",
              "roomID":"main","agentID":"worker","updatedAt":"2026-12-16T12:00:00Z","result":"Verified",
              "revisions":[{"previousResult":"OK","request":"Try landscape"}]},
             {"id":"1234aaaa","title":"More","description":"","status":"inProgress","updatedAt":"2026-12-16T12:00:00Z"}]
            """#
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class LimitsEndpoint: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.path == "/api/limits" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json = #"""
        {"providers":[
         {"name":"Claude","hint":"h","updatedAt":"2026-12-16T12:00:00Z",
          "windows":[{"label":"5h","remaining":75,"resetsAt":"2026-12-16T15:00:00Z"}]},
         {"name":"Gemini","hint":"h","windows":[]}]}
        """#
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class NotificationEndpoint: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.path == "/api/notifications", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token-1234567" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json: String
        switch URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
        case nil:
            json = #"{"cursor":"mac:0","events":[]}"#
        case [URLQueryItem(name: "cursor", value: "mac:0")]:
            json = #"{"cursor":"mac:1","events":[{"id":"mac:1","title":"Task completed","body":"Release build"}]}"#
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
