import SwiftUI
import UIKit
import UserNotifications

@main
struct AshTermRemoteApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var model = RemoteModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

/// Receives what only an app delegate gets: the push token, and notifications while the app is open.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushRegistration.shared.device = API.PushDevice(token: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushRegistration.shared.device = nil
        NSLog("Push registration failed: %@", error.localizedDescription)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Not the `async` variant: it reports completion from a background thread, where UIKit aborts the app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let target = API.NotificationTarget(userInfo: response.notification.request.content.userInfo["target"])
        DispatchQueue.main.async {
            if let target { Navigation.shared.pending = target }
            completionHandler()
        }
    }
}

struct RootView: View {
    @Environment(RemoteModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if model.pairing == nil {
                PairingView()
            } else {
                MainTabs()
                    // Polls only while the app is in front, like the web remote.
                    .task(id: PollKey(pairing: model.pairing, active: scenePhase == .active)) {
                        guard scenePhase == .active else { return }
                        await model.pollState()
                    }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 90)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
    }

    private struct PollKey: Equatable {
        let pairing: Pairing?
        let active: Bool
    }
}

struct MainTabs: View {
    @Environment(RemoteModel.self) private var model

    var body: some View {
        @Bindable var navigation = Navigation.shared
        TabView(selection: $navigation.tab) {
            Tab("Chats", systemImage: "bubble.left.and.bubble.right", value: Navigation.Tab.chats) {
                ProjectsView()
            }
            Tab("Approvals", systemImage: "checkmark.shield", value: Navigation.Tab.approvals) {
                ApprovalsView()
            }
            .badge(model.waitingCount)
            Tab("Sessions", systemImage: "terminal", value: Navigation.Tab.sessions) {
                SessionsView()
            }
            Tab("Mac", systemImage: "desktopcomputer", value: Navigation.Tab.mac) {
                MacView()
            }
        }
        .task(id: navigation.pending) {
            guard let target = navigation.pending else { return }
            // The last known approvals are from before the app was left.
            if target.kind == "session" { await model.refreshState() }
            guard !Task.isCancelled else { return }
            navigation.open(target, waiting: Set(model.state?.approvals.map(\.sessionID) ?? []))
            navigation.pending = nil
        }
    }
}

/// A green or red dot for the toolbar: whether the Mac answered the last call.
struct ConnectionDot: View {
    @Environment(RemoteModel.self) private var model

    var body: some View {
        Circle()
            .fill(model.connection == .online ? Color.green : model.connection == .connecting ? .gray : .red)
            .frame(width: 8, height: 8)
            .accessibilityLabel(model.connection == .online ? "Connected" : "Not connected")
    }
}
