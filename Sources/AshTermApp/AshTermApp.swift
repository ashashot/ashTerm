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

        Window("Отчёт", id: "report") {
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
            Button("Новая сессия") { store.newSessionFromCurrent() }
                .keyboardShortcut("t")
            Button("Новый проект…") { store.presentedSheet = .newProject }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandMenu("Агенты") {
            ForEach(AgentCatalog.presets) { preset in
                Button(preset.title) { store.quickLaunch(preset) }
            }
            Divider()
            Button("Запустить агента…") { store.presentedSheet = .launchAgent }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Новый проект…") { store.presentedSheet = .newProject }
            Divider()
            Button("Отчёт о расходах…") { openWindow(id: "report") }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Закрыть сессию") { store.requestCloseSelected() }
                .keyboardShortcut("w")
                .disabled(store.selected == nil)
        }
        CommandMenu("Сессия") {
            Button("Разделить по вертикали") { store.split(.sideBySide) }
                .keyboardShortcut("d")
            Button("Разделить по горизонтали") { store.split(.stacked) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Следующая панель") { store.focusPane(offset: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Предыдущая панель") { store.focusPane(offset: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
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
        CommandGroup(after: .textEditing) {
            Button("Найти…") { store.selected?.terminalView.find(.showFindPanel) }
                .keyboardShortcut("f")
            Button("Найти далее") { store.selected?.terminalView.find(.next) }
                .keyboardShortcut("g")
            Button("Найти ранее") { store.selected?.terminalView.find(.previous) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            Button("Очистить прокрутку") { store.selected?.terminalView.clearHistory() }
                .keyboardShortcut("k")
            Button("Предыдущая команда") { store.selected?.terminalView.jumpToPrompt(forward: false) }
                .keyboardShortcut(.upArrow)
            Button("Следующая команда") { store.selected?.terminalView.jumpToPrompt(forward: true) }
                .keyboardShortcut(.downArrow)
        }
        CommandGroup(after: .sidebar) {
            Button("Информация о сессии") { store.isInspectorPresented.toggle() }
                .keyboardShortcut("i")
        }
    }
}
