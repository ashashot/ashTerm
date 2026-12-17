import AppKit
import SwiftUI

@main
struct AshTermApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = SessionStore()
    @AppStorage(Preferences.showMenuBarItem) private var showMenuBarItem = true

    var body: some Scene {
        Window("ashTerm", id: "main") {
            MainView()
                .environment(store)
                .environment(\.locale, Format.locale)
                .onAppear { appDelegate.store = store }
        }
        .defaultSize(width: 1400, height: 860)
        .commands { SessionCommands(store: store) }

        Window("Report", id: "report") {
            ReportView()
                .environment(store)
                .environment(\.locale, Format.locale)
        }
        .defaultSize(width: 760, height: 640)

        Settings {
            SettingsView()
                .environment(store)
                .environment(\.locale, Format.locale)
        }

        MenuBarExtra(isInserted: $showMenuBarItem) {
            MenuBarContent()
                .environment(store)
        } label: {
            MenuBarLabel()
                .environment(store)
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
                alert.messageText = "Quit ashTerm?"
                alert.informativeText = busy.map { "\($0.displayName): \($0.summary.jobsDescription())" }
                    .joined(separator: "\n") + "\n\nAll of this will be terminated."
                alert.addButton(withTitle: "Terminate All and Quit").hasDestructiveAction = true
                alert.addButton(withTitle: "Cancel")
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
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Session") { store.newSessionFromCurrent() }
                .keyboardShortcut("t")
            Button("New Project…") { store.presentedSheet = .newProject }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandMenu("Agents") {
            AgentPresetMenuItems { store.quickLaunch($0) }
            Divider()
            Button("Launch Agent…") { store.presentedSheet = .launchAgent }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("New Project…") { store.presentedSheet = .newProject }
            Divider()
            Button("Spending Report…") { openWindow(id: "report") }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close Session") { store.requestCloseSelected() }
                .keyboardShortcut("w")
                .disabled(store.selected == nil)
        }
        CommandMenu("Session") {
            Button("Split Vertically") { store.split(.sideBySide) }
                .keyboardShortcut("d")
            Button("Split Horizontally") { store.split(.stacked) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Next Pane") { store.focusPane(offset: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Previous Pane") { store.focusPane(offset: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
            Button("Next Session") { store.selectNext(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Session") { store.selectNext(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
            ForEach(1...9, id: \.self) { number in
                Button("Session \(number)") { store.select(index: number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character(String(number))))
            }
        }
        CommandGroup(after: .textEditing) {
            Button("Find…") { store.selected?.terminalView.find(.showFindPanel) }
                .keyboardShortcut("f")
            Button("Find Next") { store.selected?.terminalView.find(.next) }
                .keyboardShortcut("g")
            Button("Find Previous") { store.selected?.terminalView.find(.previous) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            Button("Clear Scrollback") { store.selected?.terminalView.clearHistory() }
                .keyboardShortcut("k")
            Button("Previous Command") { store.selected?.terminalView.jumpToPrompt(forward: false) }
                .keyboardShortcut(.upArrow)
            Button("Next Command") { store.selected?.terminalView.jumpToPrompt(forward: true) }
                .keyboardShortcut(.downArrow)
        }
        CommandGroup(after: .sidebar) {
            Button("Session Info") { store.isInspectorPresented.toggle() }
                .keyboardShortcut("i")
        }
    }
}
