import Foundation
import Observation
import UIKit
import UserNotifications

/// The push token iOS gave this launch of the app, if any.
@MainActor
final class PushRegistration {
    static let shared = PushRegistration()
    var device: API.PushDevice?
}

/// The tabs and the screens pushed in them, so a tapped notification can open its place.
@MainActor @Observable
final class Navigation {
    enum Tab: Hashable { case chats, approvals, sessions, mac }

    /// A screen of the Chats tab.
    enum ProjectScreen: Hashable {
        case chat(String)
        /// The task, if any, is scrolled to and unfolded.
        case tasks(String, task: String?)
    }

    static let shared = Navigation()

    var tab = Tab.chats
    var projects: [ProjectScreen] = []
    var approvals: [SessionLink] = []
    var sessions: [SessionLink] = []
    /// A tapped notification that has not been opened yet.
    var pending: API.NotificationTarget?

    /// `waiting` holds the sessions that can be answered in Approvals.
    func open(_ target: API.NotificationTarget, waiting: Set<String>) {
        switch (target.kind, target.project, target.id) {
        case ("task", let project?, let id):
            tab = .chats
            projects = [.chat(project), .tasks(project, task: id)]
        case ("chat", let project?, _), ("project", let project?, _):
            tab = .chats
            projects = [.chat(project)]
        case ("session", _, let id?) where waiting.contains(id):
            tab = .approvals
            approvals = []
        case ("session", _, let id?):
            tab = .sessions
            sessions = [SessionLink(id: id)]
        default:
            break
        }
    }
}

/// When to tell the Mac about this phone again. A Mac that was updated, or got or lost its push key,
/// while the app stays open is noticed within a minute.
struct PushRenewal {
    static let interval: TimeInterval = 60
    private var last: (device: API.PushDevice, date: Date)?

    func isDue(for device: API.PushDevice, now: Date = .now) -> Bool {
        guard let last, last.device == device else { return true }
        return now.timeIntervalSince(last.date) >= Self.interval
    }

    mutating func record(_ device: API.PushDevice, now: Date = .now) {
        last = (device, now)
    }
}

/// The app's state: the pairing, the Mac's last known state and the connection.
/// Views poll through it while they are on screen, as the web remote does.
@MainActor @Observable
final class RemoteModel {
    enum Connection: Equatable {
        case connecting
        case online
        case offline(String)
    }

    private(set) var pairing: Pairing?
    private(set) var state: API.State?
    private(set) var connection: Connection = .connecting
    private(set) var notificationPermission: UNAuthorizationStatus = .notDetermined
    @ObservationIgnored private var notificationCursor = NotificationCursor()
    /// The Mac pushes to this phone, so the polled feed must not show the same events again.
    private(set) var receivesPushes = false
    @ObservationIgnored private var pushRenewal = PushRenewal()
    /// A short message shown over the content, like the web remote's toast.
    var toast: String?

    init(pairing: Pairing? = PairingStore.load()) {
        self.pairing = pairing
        #if DEBUG
        // Simulators have no camera: `ASHTERM_PAIRING_LINK` pairs a debug build at launch.
        if let link = ProcessInfo.processInfo.environment["ASHTERM_PAIRING_LINK"], let debug = Pairing(link: link) {
            self.pairing = debug
        }
        #endif
    }

    var client: APIClient? {
        pairing.map { APIClient(pairing: $0, device: UIDevice.current.model) }
    }

    var waitingCount: Int { state?.approvals.count ?? 0 }

    // MARK: Pairing

    /// Checks the link against the Mac before keeping it, so a stale QR code is caught at once.
    func pair(with pairing: Pairing) async throws {
        let client = APIClient(pairing: pairing, device: UIDevice.current.model)
        let state = try await client.state()
        PairingStore.save(pairing)
        resetNotifications()
        self.pairing = pairing
        self.state = state
        connection = .online
    }

    func unpair() {
        if let client, let device = PushRegistration.shared.device {
            // Best effort: a Mac that is away keeps pushing until its token is regenerated.
            Task { try? await client.unregisterPush(device) }
        }
        PairingStore.clear()
        pairing = nil
        resetNotifications()
        Navigation.shared.pending = nil
        state = nil
        connection = .connecting
    }

    // MARK: Polling

    /// Refreshes the state every few seconds while the caller's task lives.
    func pollState(every interval: Duration = .seconds(2.5)) async {
        await refreshNotificationPermission()
        // Ask again each time the app opens: the Mac may have got or lost its push key.
        pushRenewal = PushRenewal()
        while !Task.isCancelled {
            await refreshState()
            if connection == .online {
                await registerForPushes()
                await refreshNotifications()
            }
            try? await Task.sleep(for: interval)
        }
    }

    func requestNotifications() async {
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            show(error.localizedDescription)
        }
        await refreshNotificationPermission()
    }

    private func refreshNotificationPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationPermission = settings.authorizationStatus
        if notificationPermission == .authorized { UIApplication.shared.registerForRemoteNotifications() }
    }

    private func resetNotifications() {
        notificationCursor = NotificationCursor()
        receivesPushes = false
        pushRenewal = PushRenewal()
    }

    private func registerForPushes() async {
        guard notificationPermission == .authorized, let client,
              let device = PushRegistration.shared.device, pushRenewal.isDue(for: device) else { return }
        do {
            let status = try await client.registerPush(device)
            guard pairing == client.pairing else { return }
            pushRenewal.record(device)
            receivesPushes = status.enabled
        } catch APIError.server {
            // An older ashTerm without push support: keep showing the polled feed.
            guard pairing == client.pairing else { return }
            pushRenewal.record(device)
            receivesPushes = false
        } catch {
            // Offline: the next poll tries again.
        }
    }

    private func refreshNotifications() async {
        guard !receivesPushes else {
            // If pushes stop, the feed resumes from that moment instead of replaying what was pushed.
            notificationCursor = NotificationCursor()
            return
        }
        guard notificationPermission == .authorized, !Task.isCancelled, let client else { return }
        let cursor = notificationCursor.value
        guard let page = try? await client.notifications(after: cursor),
              !Task.isCancelled, pairing == client.pairing else { return }
        let center = UNUserNotificationCenter.current()
        for event in notificationCursor.accept(page, requestedAfter: cursor) {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.body
            content.sound = .default
            if let target = event.target { content.userInfo = ["target": target.userInfo] }
            let request = UNNotificationRequest(identifier: event.id, content: content, trigger: nil)
            center.add(request, withCompletionHandler: nil)
        }
    }

    func refreshState() async {
        guard let client else { return }
        do {
            let state = try await client.state()
            if state != self.state { self.state = state }
            connection = .online
        } catch {
            handle(error)
        }
    }

    // MARK: Actions

    func answer(_ approval: API.Approval, approve: Bool) async {
        guard let client else { return }
        do {
            state = try await client.answer(API.ApprovalRequest(sessionID: approval.sessionID, approve: approve))
            connection = .online
            show(approve ? "Approved" : "Rejected")
        } catch {
            handle(error, announce: true)
            await refreshState()
        }
    }

    /// Records a failed call: a lost pairing sends the user back to pairing, anything else shows offline.
    func handle(_ error: Error, announce: Bool = false) {
        if error is CancellationError { return }
        switch error as? APIError {
        case .notPaired?:
            unpair()
            show(APIError.notPaired.localizedDescription)
        case .offline(let reason)?:
            connection = .offline(reason)
            if announce { show(reason) }
        default:
            if announce { show(error.localizedDescription) }
        }
    }

    func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if toast == message { toast = nil }
        }
    }
}
