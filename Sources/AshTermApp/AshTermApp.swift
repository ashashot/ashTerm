import AppKit
import SwiftUI

@main
struct AshTermApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = SessionStore()

    var body: some Scene {
        Window("ashTerm", id: "main") {
            MainView()
                .environment(store)
                .onAppear { appDelegate.store = store }
        }
        .defaultSize(width: 1400, height: 860)
        .commands { SessionCommands(store: store) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: SessionStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when started as a bare executable (swift run) rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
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
                alert.messageText = "Выйти из ashTerm?"
                alert.informativeText = busy.map { "\($0.displayName): \($0.summary.jobsDescription())" }
                    .joined(separator: "\n") + "\n\nВсё это будет завершено."
                alert.addButton(withTitle: "Завершить всё и выйти").hasDestructiveAction = true
                alert.addButton(withTitle: "Отмена")
                guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            }
            Task {
                await store.terminateAll()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }
}

struct SessionCommands: Commands {
    let store: SessionStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Новая сессия") { store.newSessionFromCurrent() }
                .keyboardShortcut("t")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Закрыть сессию") { store.requestCloseSelected() }
                .keyboardShortcut("w")
                .disabled(store.selected == nil)
        }
        CommandMenu("Сессия") {
            Button("Следующая сессия") { store.selectNext(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Предыдущая сессия") { store.selectNext(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
            ForEach(1...9, id: \.self) { number in
                Button("Сессия \(number)") { store.select(index: number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character(String(number))))
            }
        }
        CommandGroup(after: .sidebar) {
            Button("Информация о сессии") { store.isInspectorPresented.toggle() }
                .keyboardShortcut("i")
        }
    }
}
