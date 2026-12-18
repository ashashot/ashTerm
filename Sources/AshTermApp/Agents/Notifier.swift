import AppKit
import AshCore
import UserNotifications

/// Posts macOS notifications and routes clicks back to what they are about.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// Called when the user clicks a notification.
    var onOpen: ((NotificationTarget) -> Void)?
    private var isAvailable = false

    func setUp() {
        // UNUserNotificationCenter crashes outside an app bundle (e.g. `swift run`).
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        isAvailable = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// The one way out: every notification passes the user's switches here.
    /// `target` opens on click; without one the click only brings ashTerm to the front.
    func post(_ category: NotificationCategory, title: String, body: String, target: NotificationTarget?) {
        guard isAvailable, Preferences.notificationSettings.allows(category) else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = UserDefaults.standard.bool(forKey: Preferences.notificationSound) ? .default : nil
        if let target {
            content.userInfo = ["target": target.userInfo]
            content.threadIdentifier = target.project ?? target.id ?? target.kind.rawValue
        }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let target = NotificationTarget(userInfo: response.notification.request.content.userInfo["target"])
        await MainActor.run {
            NSApp.activate()
            if let target { onOpen?(target) }
        }
    }

    /// Show banners even while ashTerm is frontmost: the session in question may be another one.
    /// They also stay in Notification Center, so a missed banner can be read later.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        notification.request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }
}

/// User preferences, shared by the settings window and the store.
enum Preferences {
    static let notifyAgentFinished = "notifyAgentFinished"
    static let notifyAttention = "notifyAttention"
    static let notificationsEnabled = "notificationsEnabled"
    static let notifyTaskCompleted = "notifyTaskCompleted"
    static let notifyTaskStatus = "notifyTaskStatus"
    static let notifyCritical = "notifyCritical"
    static let notifyResources = "notifyResources"
    static let notificationSound = "notificationSound"
    /// Percent of a usage window used, 75…100.
    static let notifyUsageThreshold = "notifyUsageThreshold"
    static let sessionBudgetUSD = "sessionBudgetUSD"
    static let projectsDirectory = "projectsDirectory"
    /// Project folders added by hand: JSON array of `ExternalProject`.
    static let externalProjects = "externalProjects"
    static let dailyBudgetUSD = "dailyBudgetUSD"
    static let recordCommands = "recordCommands"
    static let showHistoryInSidebar = "showHistoryInSidebar"
    static let saveOutput = "saveOutput"
    static let outputLimitMB = "outputLimitMB"
    /// 0 keeps history forever.
    static let historyRetentionDays = "historyRetentionDays"
    /// Standing instructions passed to every agent started from the app.
    static let agentInstructions = "agentInstructions"
    /// Claude Code with a local model: server address, model name, and built-in Uzu toggle.
    static let useBuiltinUzuServer = "useBuiltinUzuServer"
    static let localModelServer = "localModelServer"
    static let localModelName = "localModelName"
    /// Agent picked last time in the new project sheet.
    static let newProjectPresetID = "newProjectPresetID"
    static let inspectorDock = "inspectorDock"
    static let inspectorBottomHeight = "inspectorBottomHeight"
    /// First-run onboarding was shown and dismissed (docs/DESIGN.md §3).
    static let onboardingCompleted = "onboardingCompleted"

    static var notificationSettings: NotificationSettings {
        let switches: [(NotificationCategory, String)] = [
            (.taskCompleted, notifyTaskCompleted), (.taskStatusChanged, notifyTaskStatus),
            (.agentFinished, notifyAgentFinished),
            (.attention, notifyAttention), (.critical, notifyCritical), (.resources, notifyResources),
        ]
        let defaults = UserDefaults.standard
        return NotificationSettings(isEnabled: defaults.bool(forKey: notificationsEnabled),
                                    categories: Set(switches.filter { defaults.bool(forKey: $0.1) }.map(\.0)))
    }

    static func register() {
        let sites = NSHomeDirectory() + "/Sites"
        UserDefaults.standard.register(defaults: [
            notifyAgentFinished: true,
            notifyAttention: true,
            notificationsEnabled: true,
            notifyTaskCompleted: true,
            notifyTaskStatus: true,
            notifyCritical: true,
            notifyResources: true,
            notificationSound: true,
            notifyUsageThreshold: 90,
            sessionBudgetUSD: 0.0,
            dailyBudgetUSD: 0.0,
            recordCommands: true,
            saveOutput: true,
            outputLimitMB: 5,
            historyRetentionDays: 0,
            themeID: ThemeLibrary.systemID,
            fontName: TerminalProfile.systemFontName,
            fontSize: 13.0,
            cursorShape: CursorShape.block.rawValue,
            cursorBlinks: true,
            optionAsMeta: false,
            onboardingCompleted: false,
            projectsDirectory: FileManager.default.fileExists(atPath: sites) ? sites : NSHomeDirectory(),
        ])
    }
}
