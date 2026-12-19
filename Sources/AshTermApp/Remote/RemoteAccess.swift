import AppKit
import AshCore
import Foundation
import Security

extension Preferences {
    /// The phone remote: on/off, its port, the pairing token and whether the phone may type into terminals.
    static let remoteEnabled = "remoteEnabled"
    static let remotePort = "remotePort"
    /// Where the token was before the Keychain; now only a fallback.
    static let remoteToken = "remoteToken"
    static let remoteAllowTyping = "remoteAllowTyping"
    static let remotePushDevices = "remotePushDevices"
}

/// Control from a phone: ashTerm serves a small web app and a JSON API on the local network.
/// The phone opens the pairing link once (QR code in Settings → Remote) and keeps the token;
/// every API call carries it. Off by default.
@MainActor @Observable
final class RemoteAccess {
    static let shared = RemoteAccess()

    struct Device: Identifiable, Equatable {
        var id: String { address }
        let address: String
        var agent: String
        var lastSeen: Date
    }

    private(set) var state: HTTPServer.State = .stopped
    private(set) var devices: [Device] = []
    private(set) var token: String

    @ObservationIgnored weak var store: SessionStore?
    @ObservationIgnored private var server: HTTPServer?
    @ObservationIgnored private var lockout = RemoteLockout()
    @ObservationIgnored private var iconPNG: Data?

    /// Phones that receive push notifications; the signing key is in the Keychain.
    private(set) var pushDevices: [PushDevice] = []
    private(set) var pushKeyID: String?
    private(set) var pushError: String?
    @ObservationIgnored private var pushKey: PushKey? { didSet { pushKeyID = pushKey?.id } }
    @ObservationIgnored private let pushSender = PushSender()

    private init() {
        let defaults = UserDefaults.standard
        token = RemoteTokenStore.load()
        pushDevices = defaults.data(forKey: Preferences.remotePushDevices)
            .flatMap { try? JSONDecoder().decode([PushDevice].self, from: $0) } ?? []
        pushKey = PushKeyStore.load()
        pushKeyID = pushKey?.id
    }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Preferences.remoteEnabled) }
    var allowsTyping: Bool { UserDefaults.standard.bool(forKey: Preferences.remoteAllowTyping) }

    var port: UInt16 {
        let saved = UserDefaults.standard.integer(forKey: Preferences.remotePort)
        return (1024...65_535).contains(saved) ? UInt16(saved) : RemoteAuth.defaultPort
    }

    /// Links a phone can open, the Bonjour name first.
    var pairingURLs: [String] {
        let hosts = [RemoteAuth.localHostName].compactMap(\.self) + RemoteAuth.ipv4Addresses.map(\.address)
        return hosts.map { RemoteAuth.pairingURL(host: $0, port: port, token: token) }
    }

    // MARK: Lifecycle

    func attach(_ store: SessionStore) {
        self.store = store
        sync()
    }

    /// Starts or stops the server to match the settings.
    func sync() {
        guard isEnabled else {
            server?.stop()
            server = nil
            state = .stopped
            return
        }
        let server = HTTPServer { [weak self] request in
            await self?.handle(request) ?? .error(503, "ashTerm is quitting")
        }
        server.onStateChange = { [weak self] in self?.state = $0 }
        do {
            self.server?.stop()
            state = .starting
            let name = Host.current().localizedName ?? "ashTerm"
            try server.start(port: port, serviceName: "ashTerm on \(name)")
            self.server = server
            do { try RemoteAudio().removeExpired() }
            catch { NSLog("Could not clean up remote recordings: %@", error.localizedDescription) }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        server?.stop()
        server = nil
    }

    /// A new token: every paired phone has to scan the code again.
    func regenerateToken() {
        token = RemoteAuth.newToken()
        RemoteTokenStore.save(token)
        devices = []
        setPushDevices([])
        lockout.reset()
    }

    // MARK: Push notifications

    func importPushKey(from url: URL) {
        do {
            let key = try PushKey(fileName: url.lastPathComponent, pem: String(contentsOf: url, encoding: .utf8))
            let status = PushKeyStore.save(key)
            guard status == errSecSuccess else {
                pushError = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
                return
            }
            pushKey = key
            pushError = nil
        } catch PushKey.Failure.fileName {
            pushError = InterfaceLanguage.current.text("Choose the file as Apple named it: AuthKey_XXXXXXXXXX.p8.")
        } catch PushKey.Failure.contents {
            pushError = InterfaceLanguage.current.text("This file is not an Apple push key.")
        } catch {
            pushError = error.localizedDescription
        }
    }

    func removePushKey() {
        PushKeyStore.clear()
        pushKey = nil
        pushError = nil
    }

    func sendTestPush() {
        push(.init(id: UUID().uuidString, title: "ashTerm",
                   body: InterfaceLanguage.current.text("Notifications from this Mac work.")))
    }

    func push(_ event: RemoteNotifications.Event) {
        guard isEnabled, let pushKey else { return }
        for device in pushDevices {
            Task {
                let result = await pushSender.send(event, to: device, key: pushKey)
                switch result {
                case .delivered: pushError = nil
                case .unregistered: setPushDevices(pushDevices.filter { $0 != device })
                case .failed(let reason):
                    pushError = reason
                    NSLog("Push notification failed: %@", reason)
                }
            }
        }
    }

    /// Tells the phone whether pushes will come, so it knows whether to show the polled feed itself.
    private func registerPush(_ device: PushDevice?) -> HTTPResponse {
        guard let device, device.isValid else { return .error(400, "Invalid push token.") }
        // The newest phones stay; nobody pairs more than a handful.
        setPushDevices((pushDevices.filter { $0.token != device.token } + [device]).suffix(10))
        return .json(["enabled": pushKey != nil])
    }

    private func unregisterPush(_ device: PushDevice?) -> HTTPResponse {
        guard let device else { return .error(400, "Invalid push token.") }
        setPushDevices(pushDevices.filter { $0.token != device.token })
        return HTTPResponse(status: 204)
    }

    private func setPushDevices(_ devices: [PushDevice]) {
        guard devices != pushDevices else { return }
        pushDevices = devices
        UserDefaults.standard.set(try? JSONEncoder().encode(devices), forKey: Preferences.remotePushDevices)
    }

    // MARK: Routing

    private func handle(_ request: HTTPRequest) async -> HTTPResponse {
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return .text(RemoteWebApp.html, type: "text/html; charset=utf-8")
        case ("GET", "/manifest.webmanifest"):
            return .text(RemoteWebApp.manifest, type: "application/manifest+json")
        case ("GET", "/icon.png"), ("GET", "/apple-touch-icon.png"):
            return HTTPResponse(contentType: "image/png", body: appIcon(), headers: ["Cache-Control": "max-age=86400"])
        default:
            break
        }
        guard request.path.hasPrefix("/api/") else { return .error(404, "not found") }
        guard !lockout.isLocked(request.remote) else { return .error(429, "too many wrong tokens, try again later") }
        guard RemoteAuth.matches(RemoteAuth.token(of: request), token: token) else {
            lockout.recordFailure(request.remote)
            return .error(401, "not paired")
        }
        seen(request)
        switch (request.method, request.path) {
        case ("POST", "/api/push"): return registerPush(request.decode(PushDevice.self))
        case ("POST", "/api/push/remove"): return unregisterPush(request.decode(PushDevice.self))
        default: break
        }
        guard let store else { return .error(503, "ashTerm is starting") }
        let api = RemoteAPI(store: store, allowsTyping: allowsTyping)
        switch (request.method, request.path) {
        case ("GET", "/api/state"): return api.state()
        case ("GET", "/api/limits"): return await api.limits()
        case ("GET", "/api/notifications"): return .json(store.remoteNotifications.page(after: request.query["cursor"]))
        case ("GET", "/api/tasks"): return api.tasks(project: request.query["project"] ?? "")
        case ("POST", "/api/tasks"): return api.createTask(request.decode(RemoteAPI.NewTask.self))
        case ("GET", "/api/chat"): return api.chat(project: request.query["project"] ?? "")
        case ("POST", "/api/chat"): return api.send(request.decode(RemoteAPI.SendRequest.self))
        case ("POST", "/api/approval"): return api.answer(request.decode(RemoteAPI.ApprovalRequest.self))
        case ("GET", "/api/session"): return api.screen(id: request.query["id"] ?? "")
        case ("POST", "/api/session/input"): return api.input(request.decode(RemoteAPI.InputRequest.self))
        default: return .error(404, "not found")
        }
    }

    private func seen(_ request: HTTPRequest) {
        let agent = Self.deviceName(userAgent: request.headers["user-agent"] ?? "")
        if let index = devices.firstIndex(where: { $0.address == request.remote }) {
            // Polling every few seconds should not redraw Settings every few seconds.
            if Date().timeIntervalSince(devices[index].lastSeen) > 30 || devices[index].agent != agent {
                devices[index].lastSeen = Date()
                devices[index].agent = agent
            }
        } else {
            devices.append(Device(address: request.remote, agent: agent, lastSeen: Date()))
        }
    }

    static func deviceName(userAgent: String) -> String {
        for name in ["iPhone", "iPad", "Android", "Macintosh", "Windows"] where userAgent.contains(name) {
            return name == "Macintosh" ? "Mac" : name
        }
        return "Browser"
    }

    private func appIcon() -> Data {
        if let iconPNG { return iconPNG }
        let size = NSSize(width: 180, height: 180)
        let image = NSImage(size: size, flipped: false) { rect in
            NSApp.applicationIconImage.draw(in: rect)
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return Data() }
        iconPNG = png
        return png
    }
}

/// Keeps the APNs signing key in the Keychain: anyone who has it can push to the phone app.
private enum PushKeyStore {
    private static let item = KeychainItem(service: "com.mbx.ashterm.push", account: "apns-key")

    static func load() -> PushKey? {
        item.load().data.flatMap { try? JSONDecoder().decode(PushKey.self, from: $0) }
    }

    static func save(_ key: PushKey) -> OSStatus {
        guard let data = try? JSONEncoder().encode(key) else { return errSecParam }
        return item.save(data)
    }

    static func clear() { item.clear() }
}

/// Keeps the pairing token in the Keychain: anyone who has it can control ashTerm.
private enum RemoteTokenStore {
    private static let item = KeychainItem(service: "com.mbx.ashterm.remote", account: "pairing-token")

    static func load() -> String {
        let defaults = UserDefaults.standard
        // Left by an older version, or by a save the Keychain refused: newer than the Keychain's.
        if let saved = defaults.string(forKey: Preferences.remoteToken), !saved.isEmpty {
            save(saved)
            return saved
        }
        let (data, status) = item.load()
        if let data, let token = String(data: data, encoding: .utf8), !token.isEmpty { return token }
        let token = RemoteAuth.newToken()
        if status == errSecSuccess || status == errSecItemNotFound {
            save(token)
        } else {
            // The saved token is only out of reach now: keep it for the next launch.
            NSLog("Could not read the remote token from the Keychain: %d", status)
        }
        return token
    }

    static func save(_ token: String) {
        let status = item.save(Data(token.utf8))
        if status == errSecSuccess {
            UserDefaults.standard.removeObject(forKey: Preferences.remoteToken)
        } else {
            // Better than unpairing the phones at the next launch.
            NSLog("Could not save the remote token in the Keychain: %d", status)
            UserDefaults.standard.set(token, forKey: Preferences.remoteToken)
        }
    }
}

private struct KeychainItem {
    let service: String
    let account: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func load() -> (data: Data?, status: OSStatus) {
        var result: AnyObject?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        return (result as? Data, status)
    }

    func save(_ data: Data) -> OSStatus {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        return SecItemAdd(query.merging([kSecValueData as String: data]) { $1 } as CFDictionary, nil)
    }

    func clear() { SecItemDelete(query as CFDictionary) }
}

/// The JSON API the phone app talks to. Built per request around the live store.
@MainActor
struct RemoteAPI {
    let store: SessionStore
    let allowsTyping: Bool

    // MARK: State

    struct State: Encodable {
        let mac: String
        let allowsTyping: Bool
        let projects: [Project]
        let approvals: [Approval]
        let sessions: [Session]
    }

    struct Project: Encodable {
        let path: String
        let name: String
        let rooms: [RoomInfo]
        let agents: [Agent]
        let lastMessage: Message?
        let waiting: Int
    }

    struct RoomInfo: Encodable {
        let id: String
        let name: String
    }

    struct Agent: Encodable {
        let id: String
        let name: String
        let title: String
        let roomID: String
        let activity: String
        let sessionID: String?
    }

    struct Approval: Encodable {
        let sessionID: String
        let title: String
        let question: String?
        let project: String?
        let room: String?
        let since: Date
        let canAnswer: Bool
    }

    struct Session: Encodable {
        let id: String
        let title: String
        let detail: String?
        let status: String?
        let directory: String
    }

    struct Message: Encodable {
        let id: String
        let date: Date
        let from: String
        let mine: Bool
        let to: [String]
        let text: String
        let status: String?
    }

    func state() -> HTTPResponse {
        let projects = store.rooms.filter { !$0.value.agents.isEmpty }.map { path, roster in
            if store.chats[path] == nil { store.reloadChat(path) }
            let waiting = store.approvals(in: path).count
            return Project(
                path: path,
                name: URL(fileURLWithPath: path).lastPathComponent,
                rooms: roster.rooms.map { RoomInfo(id: $0.id, name: $0.name) },
                agents: roster.agents.map { agent(for: $0, in: roster) },
                lastMessage: store.chats[path]?.last.map { message($0, roster: roster) },
                waiting: waiting
            )
        }
        .sorted { ($0.lastMessage?.date ?? .distantPast) > ($1.lastMessage?.date ?? .distantPast) }

        let approvals = store.approvals.map {
            Approval(sessionID: $0.sessionID, title: $0.title, question: $0.question, project: $0.project,
                     room: $0.room, since: $0.since, canAnswer: $0.keys != nil)
        }
        let sessions = store.sessions.filter(\.isRunning).map { session in
            let label = store.label(for: session)
            return Session(id: session.id, title: label.title, detail: label.detail,
                           status: session.status.map { "\($0)" },
                           directory: session.summary.workingDirectory ?? session.workingDirectory)
        }
        return .json(State(mac: Host.current().localizedName ?? "Mac", allowsTyping: allowsTyping,
                           projects: projects, approvals: approvals, sessions: sessions))
    }

    private func agent(for agent: RoomAgent, in roster: Roster) -> Agent {
        Agent(id: agent.id, name: agent.name, title: store.role(id: agent.roleID)?.title ?? agent.roleID,
              roomID: roster.roomID(of: agent), activity: Self.describe(store.activity(of: agent)),
              sessionID: agent.sessionID)
    }

    static func describe(_ activity: RoomActivity) -> String {
        switch activity {
        case .working: "working"
        case .waitingForTask: "ready"
        case .needsAttention: "needs you"
        case .paused: "paused"
        case .idle: "exited"
        case .closed: "not running"
        }
    }

    // MARK: Limits

    struct LimitsResponse: Encodable {
        let providers: [ProviderLimits]
    }

    /// The same limits as the sidebar; a provider hidden in Settings is hidden on the phone too.
    func limits() async -> HTTPResponse {
        func shown(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        let claude = shown(Preferences.showClaudeLimits)
        let codex = shown(Preferences.showCodexLimits)
        let quotas = await SidebarQuota.load(claude: claude, codex: codex)
        var providers: [ProviderLimits] = []
        if claude { providers.append(.init(name: "Claude", hint: SidebarQuota.Hint.claude, quota: quotas.claude)) }
        if codex { providers.append(.init(name: "Codex", hint: SidebarQuota.Hint.codex, quota: quotas.codex)) }
        if shown(Preferences.showGeminiLimits) {
            providers.append(.init(name: "Gemini", hint: SidebarQuota.Hint.gemini,
                                   quota: SidebarQuota.gemini(in: store.sessions)))
        }
        return .json(LimitsResponse(providers: providers))
    }

    // MARK: Project tasks

    struct NewTask: Decodable {
        let project: String
        let title: String
        let description: String
        let roomID: String?
        let agentID: String?
        /// Absent in requests from an older ashTerm Remote.
        let staysUnassigned: Bool?
    }

    func tasks(project: String) -> HTTPResponse {
        guard store.rooms[project]?.agents.isEmpty == false else { return .error(404, "No such project.") }
        do {
            return .json(try store.projectTasks(project))
        } catch {
            return .error(500, "Could not read project tasks.")
        }
    }

    func createTask(_ request: NewTask?) -> HTTPResponse {
        guard let request else { return .error(400, "Invalid task.") }
        guard store.rooms[request.project]?.agents.isEmpty == false else { return .error(404, "No such project.") }
        let task = ProjectTask(title: request.title, description: request.description,
                               roomID: request.roomID, agentID: request.agentID,
                               staysUnassigned: request.staysUnassigned ?? false)
        do {
            try store.saveProjectTask(task, project: request.project, creating: true)
            return .json(["id": task.id])
        } catch let error as ProjectTaskError {
            return .error(400, error.localizedDescription)
        } catch {
            return .error(500, "Could not save the task.")
        }
    }

    // MARK: Chat

    struct ChatResponse: Encodable {
        let project: String
        let messages: [Message]
    }

    func chat(project: String) -> HTTPResponse {
        guard let roster = store.rooms[project] else { return .error(404, "no such project") }
        store.reloadChat(project)
        let messages = (store.chats[project] ?? []).suffix(300).map { message($0, roster: roster) }
        return .json(ChatResponse(project: project, messages: Array(messages)))
    }

    private func message(_ message: ChatMessage, roster: Roster) -> Message {
        let mine = message.isFromUser
        let sender = mine ? "You" : [message.fromTitle, message.from].compactMap(\.self).joined(separator: " · ")
        var status: String?
        if mine {
            let read = message.to.allSatisfy { recipient in
                roster.agents.first(where: { $0.id == recipient.agentID }).map { ($0.inboxRead ?? 0) >= recipient.mailboxEnd } ?? false
            }
            status = read ? "Read" : "Sent"
        }
        return Message(id: message.id, date: message.date, from: sender, mine: mine,
                       to: message.to.map { $0.agentID == nil ? "you" : $0.name }, text: message.text, status: status)
    }

    struct SendRequest: Decodable {
        let project: String
        /// Empty for everybody, `room:<id>` or `agent:<id>`, as in the desktop chat.
        let to: String
        let text: String?
        let audio: String?
    }

    func send(_ request: SendRequest?) -> HTTPResponse {
        guard let request, let roster = store.rooms[request.project] else { return .error(400, "bad request") }
        var text = (request.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || request.audio != nil else { return .error(400, "empty message") }
        let recipients: [RoomAgent] = if request.to.hasPrefix("agent:") {
            roster.agents.filter { "agent:" + $0.id == request.to }
        } else if request.to.hasPrefix("room:") {
            roster.agents(in: String(request.to.dropFirst("room:".count)))
        } else {
            roster.agents
        }
        guard !recipients.isEmpty else { return .error(400, "nobody to send to") }
        if let audio = request.audio {
            do {
                let path = try RemoteAudio().save(audio).path
                text += (text.isEmpty ? "" : "\n") + "Voice recording: " + path
            } catch { return audioError(error) }
        }
        store.sendFromUser(text, to: recipients, project: request.project)
        if let error = store.roomError { return .error(409, error) }
        return chat(project: request.project)
    }

    // MARK: Approvals

    struct ApprovalRequest: Decodable {
        let sessionID: String
        let approve: Bool
    }

    func answer(_ request: ApprovalRequest?) -> HTTPResponse {
        guard let request else { return .error(400, "bad request") }
        guard let approval = store.approvals.first(where: { $0.sessionID == request.sessionID }) else {
            return .error(409, "This question is no longer waiting")
        }
        guard approval.keys != nil else { return .error(409, "Answer this one in the session") }
        store.answer(approval, approve: request.approve)
        return state()
    }

    // MARK: Sessions

    struct Screen: Encodable {
        let id: String
        let title: String
        let text: String
        let canType: Bool
    }

    func screen(id: String) -> HTTPResponse {
        guard let session = store.sessions.first(where: { $0.id == id }) else { return .error(404, "session closed") }
        return .json(Screen(id: id, title: store.label(for: session).title, text: session.terminalView.screenText,
                            canType: allowsTyping && !session.isFrozen))
    }

    struct InputRequest: Decodable {
        let id: String
        /// A line typed and submitted with Return.
        let text: String?
        /// A named key: enter, esc, up, down, left, right, tab, ctrl-c, y, n, 1–9.
        let key: String?
        let audio: String?
    }

    private func audioError(_ error: Error) -> HTTPResponse {
        switch error {
        case RemoteAudio.Failure.invalidEncoding: .error(400, "Invalid recording data")
        case RemoteAudio.Failure.tooLarge: .error(413, "Recording exceeds 700 KiB")
        case RemoteAudio.Failure.unsupported: .error(415, "Expected an M4A recording")
        default: .error(500, "Could not save the recording on the Mac")
        }
    }

    static func keys(named name: String) -> String? {
        switch name {
        case "enter": "\r"
        case "esc": "\u{1b}"
        case "up": "\u{1b}[A"
        case "down": "\u{1b}[B"
        case "right": "\u{1b}[C"
        case "left": "\u{1b}[D"
        case "tab": "\t"
        case "shift-tab": "\u{1b}[Z"
        case "ctrl-c": "\u{3}"
        case "y", "n", "1", "2", "3", "4", "5", "6", "7", "8", "9": name
        default: nil
        }
    }

    func input(_ request: InputRequest?) -> HTTPResponse {
        guard allowsTyping else { return .error(403, "Typing from the phone is off in ashTerm → Settings → Remote") }
        guard let request, let session = store.sessions.first(where: { $0.id == request.id }) else {
            return .error(404, "session closed")
        }
        guard !session.isFrozen else { return .error(409, "The session is paused") }
        if let audio = request.audio {
            guard request.key == nil else { return .error(400, "Cannot send a key with audio") }
            do {
                let path = RemoteAudio.quotedPath(try RemoteAudio().save(audio))
                let caption = request.text ?? ""
                session.press(caption.isEmpty ? path : caption + " " + path)
            } catch { return audioError(error) }
        } else if let text = request.text, !text.isEmpty {
            session.submit(text)
        } else if let name = request.key, let keys = Self.keys(named: name) {
            session.press(keys)
        } else {
            return .error(400, "nothing to send")
        }
        return HTTPResponse(status: 204)
    }
}
