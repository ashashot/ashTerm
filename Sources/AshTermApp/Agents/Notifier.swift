import AppKit
import UserNotifications

/// Posts macOS notifications about sessions and routes clicks back to them.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// Called with the session ID when the user clicks a notification.
    var onOpenSession: ((String) -> Void)?
    private var isAvailable = false

    func setUp() {
        // UNUserNotificationCenter crashes outside an app bundle (e.g. `swift run`).
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        isAvailable = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func post(title: String, body: String, sessionID: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["sessionID": sessionID]
        content.threadIdentifier = sessionID
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let sessionID = response.notification.request.content.userInfo["sessionID"] as? String else { return }
        await MainActor.run {
            NSApp.activate()
            onOpenSession?(sessionID)
        }
    }

    /// Show banners even while ashTerm is frontmost: the session in question may be another one.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// User preferences, shared by the settings window and the store.
enum Preferences {
    static let notifyAgentFinished = "notifyAgentFinished"
    static let notifyAttention = "notifyAttention"
    static let sessionBudgetUSD = "sessionBudgetUSD"
    static let projectsDirectory = "projectsDirectory"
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

    static func register() {
        let sites = NSHomeDirectory() + "/Sites"
        UserDefaults.standard.register(defaults: [
            notifyAgentFinished: true,
            notifyAttention: true,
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
