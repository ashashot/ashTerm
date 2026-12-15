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

    @Test func postsSendJSON() {
        let request = client.makeRequest("/api/approval", query: [:], body: Data("{}".utf8))
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test func readsServerErrors() {
        #expect(APIClient.errorMessage(in: Data(#"{"error":"session closed"}"#.utf8)) == "session closed")
        #expect(APIClient.errorMessage(in: Data("oops".utf8)) == nil)
    }

    @Test func parsesTheDatesAshTermSends() {
        #expect(APIClient.parseDate("2026-12-15T13:26:09Z") != nil)
        #expect(APIClient.parseDate("2026-12-15T13:26:09.123Z") != nil)
        #expect(APIClient.parseDate("yesterday") == nil)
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

@Suite("Dictation")
@MainActor
struct VoiceInputTests {
    @Test func joinsPassesWithOneSpace() {
        #expect(VoiceInput.join("", "привет") == "привет")
        #expect(VoiceInput.join("Run the tests. ", " Then commit.") == "Run the tests. Then commit.")
        #expect(VoiceInput.join("done", "") == "done")
    }

    @Test func picksThePhonesPreferredLanguage() {
        let supported = ["en-US", "en-GB", "ru-RU", "de-DE"]
        #expect(VoiceInput.defaultLocale(preferred: ["ru-RU", "en-US"], supported: supported) == "ru-RU")
        #expect(VoiceInput.defaultLocale(preferred: ["ru"], supported: supported) == "ru-RU")
        #expect(VoiceInput.defaultLocale(preferred: ["de_DE"], supported: supported) == "de-DE")
        #expect(VoiceInput.defaultLocale(preferred: ["hy-AM"], supported: supported) == "en-US")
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
