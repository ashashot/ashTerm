import AppKit
import SwiftUI

@main
struct AshTermApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = SessionStore()
    @AppStorage(Preferences.showMenuBarItem) private var showMenuBarItem = true

    @AppStorage(InterfaceLanguage.preferenceKey) private var language = InterfaceLanguage.english

    var body: some Scene {
        Window("ashTerm", id: "main") {
            MainView()
                .environment(store)
                .environment(\.locale, language.locale)
                .onAppear { appDelegate.store = store }
        }
        .defaultSize(width: 1400, height: 860)
        .commands { SessionCommands(store: store, language: language) }

        Window(language.text("Spending report"), id: "report") {
            ReportView()
                .environment(store)
                .environment(\.locale, language.locale)
        }
        .defaultSize(width: 760, height: 640)

        Window(language.text("About ashTerm"), id: AboutView.windowID) {
            AboutView()
                .environment(\.locale, language.locale)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environment(store)
                .environment(\.locale, language.locale)
        }

        MenuBarExtra(isInserted: $showMenuBarItem) {
            MenuBarContent()
                .environment(store)
                .environment(\.locale, language.locale)
        } label: {
            MenuBarLabel()
                .environment(store)
                .environment(\.locale, language.locale)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: SessionStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when started as a bare executable (swift run) rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        #if DEBUG
        // `-DebugBackground YES` starts a preview copy for screenshots without taking focus
        // or starting the built-in model server.
        if UserDefaults.standard.bool(forKey: "DebugBackground") { return }
        #endif
        NSApp.activate()
        Task { await LocalModels.syncBuiltinServer() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Asks before quitting when sessions still run something, then terminates all of it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let store, !store.sessions.isEmpty else { return .terminateNow }
            let busy = store.busySessions
            if !busy.isEmpty {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = InterfaceLanguage.current.text("Quit ashTerm?")
                alert.informativeText = busy.map { "\($0.displayName): \($0.summary.jobsDescription())" }
                    .joined(separator: "\n") + "\n\n" + InterfaceLanguage.current.text("All of this will be terminated.")
                alert.addButton(withTitle: InterfaceLanguage.current.text("Terminate All and Quit")).hasDestructiveAction = true
                alert.addButton(withTitle: InterfaceLanguage.current.text("Cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            }
            Task {
                await store.terminateAll()
                store.stopControlServer()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }
}

struct SessionCommands: Commands {
    let store: SessionStore
    let language: InterfaceLanguage
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(language.text("About ashTerm")) { openWindow(id: AboutView.windowID) }
        }
        CommandGroup(replacing: .newItem) {
            Button(language.text("New Session")) { store.newSessionFromCurrent() }
                .keyboardShortcut("t")
            Button(language.text("New Project…")) { store.presentedSheet = .newProject }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button(language.text("Add Existing Folder…")) { store.chooseExistingProject() }
        }
        CommandMenu(language.text("Agents")) {
            AgentPresetMenuItems { store.quickLaunch($0) }
            Divider()
            Button(language.text("Launch Agent…")) { store.presentedSheet = .launchAgent }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button(language.text("New Project…")) { store.presentedSheet = .newProject }
            Divider()
            Button(language.text("Spending Report…")) { openWindow(id: "report") }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button(language.text("Close Session")) { store.requestCloseSelected() }
                .keyboardShortcut("w")
                .disabled(store.selected == nil)
        }
        CommandMenu(language.text("Session")) {
            Button(language.text("Split Vertically")) { store.split(.sideBySide) }
                .keyboardShortcut("d")
            Button(language.text("Split Horizontally")) { store.split(.stacked) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button(language.text("Next Pane")) { store.focusPane(offset: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button(language.text("Previous Pane")) { store.focusPane(offset: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
            Button(language.text("Next Session")) { store.selectNext(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button(language.text("Previous Session")) { store.selectNext(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
            ForEach(1...9, id: \.self) { number in
                Button(language.text("Session \(number)")) { store.select(index: number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character(String(number))))
            }
        }
        CommandGroup(after: .textEditing) {
            Button(language.text("Find…")) { store.selected?.terminalView.find(.showFindPanel) }
                .keyboardShortcut("f")
            Button(language.text("Find Next")) { store.selected?.terminalView.find(.next) }
                .keyboardShortcut("g")
            Button(language.text("Find Previous")) { store.selected?.terminalView.find(.previous) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            Button(language.text("Clear Scrollback")) { store.selected?.terminalView.clearHistory() }
                .keyboardShortcut("k")
            Button(language.text("Previous Command")) { store.selected?.terminalView.jumpToPrompt(forward: false) }
                .keyboardShortcut(.upArrow)
            Button(language.text("Next Command")) { store.selected?.terminalView.jumpToPrompt(forward: true) }
                .keyboardShortcut(.downArrow)
        }
        CommandGroup(after: .sidebar) {
            Button(language.text("Session Info")) { store.isInspectorPresented.toggle() }
                .keyboardShortcut("i")
        }
    }
}

private struct AboutView: View {
    static let windowID = "about"

    private static let profile = URL(string: "https://github.com/ashashot")!
    private static let repository = URL(string: "https://github.com/ashashot/ashTerm")!
    private static let donation = URL(string: "https://donate.stripe.com/4gMaEPeyP7bdem3eUf0Jq08")!

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// `swift run` has no bundle to read the version from.
    private var version: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String,
              let build = info?["CFBundleVersion"] as? String else { return InterfaceLanguage.current.text("Development build") }
        return InterfaceLanguage.current.text("Version \(version) (\(build))")
    }

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.sm) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            VStack(spacing: DesignTokens.Spacing.xxs) {
                Text("ashTerm")
                    .font(.title.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(version)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Text("A native macOS terminal for working with teams of AI coding agents.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Created and maintained by Ashot Mirzoian")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DesignTokens.Spacing.md) {
                Link("Author on GitHub", destination: Self.profile)
                    .help(Self.profile.absoluteString)
                Link("Source Code", destination: Self.repository)
                    .help(Self.repository.absoluteString)
            }
            Divider()
            Button("Donate", systemImage: "heart") { openURL(Self.donation) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help("Support ashTerm · opens Stripe in the browser")
        }
        .multilineTextAlignment(.center)
        .padding(DesignTokens.Spacing.lg)
        .frame(width: 360)
        .onExitCommand { dismiss() }
    }
}
