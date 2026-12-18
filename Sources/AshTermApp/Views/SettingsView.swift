import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// Settings with a sidebar of pages, as in docs/mockups/13-terminal.png. Every page keeps its
/// existing preference keys; only the navigation and the page headers are new.
struct SettingsView: View {
    @AppStorage("settingsPage") private var page = SettingsPage.general

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: Binding(get: { page }, set: { if let value = $0 { page = value } })) { item in
                Label(item.title, systemImage: item.symbol).tag(item)
            }
            .navigationSplitViewColumnWidth(200)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            switch page {
            case .general: SettingsPageView("General") { GeneralSettings() }
            case .terminal: TerminalSettings()
            case .agents: SettingsPageView("Agents") { AgentSettings() }
            case .roles: RolesView(showsPageHeader: true)
            case .history: SettingsPageView("History") { HistorySettings() }
            case .remote: SettingsPageView("Remote") { RemoteSettingsView() }
            }
        }
        .frame(minWidth: 760, idealWidth: 820, minHeight: 560, idealHeight: 640)
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, terminal, agents, roles, history, remote

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .terminal: "Terminal"
        case .agents: "Agents"
        case .roles: "Roles"
        case .history: "History"
        case .remote: "Remote"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .terminal: "apple.terminal"
        case .agents: "sparkles"
        case .roles: "person.2"
        case .history: "clock.arrow.circlepath"
        case .remote: "iphone"
        }
    }
}

/// A settings page: its title, an optional action on the right, then the page.
struct SettingsPageView<Accessory: View, Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: DesignTokens.TextSize.page, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                accessory.controlSize(.large)
            }
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .padding(.top, DesignTokens.Spacing.lg)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct GeneralSettings: View {
    @AppStorage(InterfaceLanguage.preferenceKey) private var language = InterfaceLanguage.english

    var body: some View {
        Form {
            Picker("Interface language", selection: $language) {
                ForEach(InterfaceLanguage.allCases) { option in
                    Text(verbatim: option.name).tag(option)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// A static sample in the chosen theme, font and size (docs/mockups/13-terminal.png).
/// Nothing runs: it only shows how the terminal will look.
private struct TerminalPreview: View {
    let profile: TerminalProfile
    let themeID: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = ThemeLibrary.palette(id: themeID, scheme: colorScheme)
        let ansi = palette.ansi
        let font = Font(profile.font)
        VStack(alignment: .leading, spacing: 4) {
            Text("❯ git status").foregroundStyle(color(ansi, 6, fallback: .cyan))
            Text("On branch main").foregroundStyle(Color(nsColor: palette.foreground.nsColor))
            Text("Working tree clean").foregroundStyle(color(ansi, 2, fallback: .green))
        }
        .font(font)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.terminalInset)
        .background(Color(nsColor: palette.background.nsColor))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the terminal theme and font")
    }

    private func color(_ ansi: [RGB]?, _ index: Int, fallback: Color) -> Color {
        guard let ansi, ansi.indices.contains(index) else { return fallback }
        return Color(nsColor: ansi[index].nsColor)
    }
}

private struct TerminalSettings: View {
    @AppStorage(Preferences.themeID) private var themeID = ThemeLibrary.systemID
    @AppStorage(Preferences.fontName) private var fontName = TerminalProfile.systemFontName
    @AppStorage(Preferences.fontSize) private var fontSize = 13.0
    @AppStorage(Preferences.cursorShape) private var cursor = CursorShape.block
    @AppStorage(Preferences.cursorBlinks) private var cursorBlinks = true
    @AppStorage(Preferences.optionAsMeta) private var optionAsMeta = false
    @State private var imported = ThemeLibrary.imported
    @State private var importError: String?
    private let fonts = TerminalProfile.availableFonts

    var body: some View {
        SettingsPageView("Terminal") {
            Button("Import iTerm2 theme…") { importTheme() }
        } content: {
            Form {
                Section {
                    Picker("Theme", selection: $themeID) {
                        Text("System").tag(ThemeLibrary.systemID)
                        ForEach(ThemeLibrary.builtIn) { Text($0.name).tag($0.id) }
                        if !imported.isEmpty {
                            Divider()
                            ForEach(imported) { Text($0.name).tag($0.id) }
                        }
                    }
                    .help("System follows light and dark appearance")
                    Picker("Font", selection: $fontName) {
                        ForEach(fonts, id: \.self) { Text($0).tag($0) }
                    }
                    LabeledContent("Size") {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            Text("\(Int(fontSize)) pt").monospacedDigit()
                            Stepper("Size", value: $fontSize, in: 9...28, step: 1).labelsHidden()
                        }
                    }
                    if let importError {
                        Label(importError, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(DesignTokens.danger)
                    }
                }
                Section {
                    TerminalPreview(profile: TerminalProfile(themeID: themeID, fontName: fontName, fontSize: fontSize,
                                                             cursor: cursor, cursorBlinks: cursorBlinks,
                                                             optionAsMeta: optionAsMeta),
                                    themeID: themeID)
                        .listRowInsets(EdgeInsets())
                }
                Section("Cursor and keyboard") {
                    Picker("Cursor", selection: $cursor) {
                        ForEach(CursorShape.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Blinking cursor", isOn: $cursorBlinks)
                    Toggle("Option as Meta", isOn: $optionAsMeta)
                        .help("Turn on for Emacs bindings and Alt keys in TUIs. Off: Option types special characters, as in Terminal.app.")
                }
            }
            .formStyle(.grouped)
        }
    }

    private func importTheme() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "itermcolors") ?? .propertyList]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        importError = nil
        for url in panel.urls {
            do {
                let palette = try ThemeLibrary.importITermColors(from: url)
                themeID = palette.id
            } catch {
                importError = InterfaceLanguage.current.text("Could not read \(url.lastPathComponent).")
            }
        }
        imported = ThemeLibrary.imported
    }
}

private struct AgentSettings: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.showClaudeLimits) private var showClaude = true
    @AppStorage(Preferences.showCodexLimits) private var showCodex = true
    @AppStorage(Preferences.showGeminiLimits) private var showGemini = true
    @AppStorage(Preferences.sessionBudgetUSD) private var sessionBudget = 0.0
    @AppStorage(Preferences.dailyBudgetUSD) private var dailyBudget = 0.0
    @AppStorage(Preferences.agentInstructions) private var agentInstructions = ""
    @AppStorage(Preferences.useBuiltinUzuServer) private var useBuiltinUzuServer = false
    @AppStorage(Preferences.localModelServer) private var localModelServer = LocalModels.defaultServer

    var body: some View {
        Form {
            Section {
                TextEditor(text: $agentInstructions)
                    .font(.body)
                    .frame(minHeight: 110)
                    .overlay(alignment: .topLeading) {
                        if agentInstructions.isEmpty {
                            Text("For example: do not mention Claude in commits and do not add Co-Authored-By. Answer in English.")
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
            } header: {
                Text("Standing instructions")
            } footer: {
                Text("Passed to Claude Code (also with a local model) at every launch from ashTerm: the agent button, ⌘⇧A, new projects, resumed conversations. They apply to all projects. An agent started by typing claude in a terminal does not get them.")
            }
            Section {
                Toggle("Use built-in Uzu server (Apple Silicon)", isOn: $useBuiltinUzuServer)
                    .onChange(of: useBuiltinUzuServer) { _, _ in
                        Task { await LocalModels.syncBuiltinServer() }
                    }
                if useBuiltinUzuServer {
                    LabeledContent("Server") {
                        Text(LocalModels.uzuServerURL)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                } else {
                    TextField("Server", text: $localModelServer, prompt: Text(LocalModels.defaultServer))
                }
                LocalModelField()
            } header: {
                Text("Local models")
            } footer: {
                Text("The “local model” presets run Claude Code or Codex against this server, without your login and free of charge. Ollama 0.14+: http://localhost:11434, LM Studio: http://localhost:1234 (Codex uses these standard addresses). Code work needs a model with tool support and a context of 32k or more, for example qwen3-coder or gpt-oss.")
            }
            Section {
                Toggle("Claude", isOn: $showClaude)
                Toggle("Codex", isOn: $showCodex)
                Toggle("Gemini", isOn: $showGemini)
            } header: {
                Text("Sidebar limits")
            } footer: {
                Text("Shows usage reported by Claude Code in ashTerm, local Codex session logs and Gemini CLI. Run /stats in Gemini to show its daily quota. Hover over a row for reset times.")
            }
            NotificationSettings()
            Section {
                TextField("Session budget, $", value: $sessionBudget, format: .number.precision(.fractionLength(0...2)))
                TextField("Daily budget, $", value: $dailyBudget, format: .number.precision(.fractionLength(0...2)))
            } header: {
                Text("Budget alerts")
            } footer: {
                Text("Based on API prices; subscription usage does not count. Set a budget to zero to turn off its alert.")
            }
        }
        .formStyle(.grouped)
        // The sections are taller than a screen: a fixed height makes the form scroll.
        .frame(height: 560)
    }
}

private struct NotificationSettings: View {
    @AppStorage(Preferences.showMenuBarItem) private var showMenuBarItem = true
    @AppStorage(Preferences.notificationsEnabled) private var isEnabled = true
    @AppStorage(Preferences.notifyTaskCompleted) private var taskCompleted = true
    @AppStorage(Preferences.notifyTaskStatus) private var taskStatus = true
    @AppStorage(Preferences.notifyAgentFinished) private var agentFinished = true
    @AppStorage(Preferences.notifyAttention) private var attention = true
    @AppStorage(Preferences.notifyCritical) private var critical = true
    @AppStorage(Preferences.notifyResources) private var resources = true
    @AppStorage(Preferences.notifyUsageThreshold) private var usageThreshold = 90
    @AppStorage(Preferences.notificationSound) private var sound = true
    @State private var permission: UNAuthorizationStatus?

    // UNUserNotificationCenter crashes outside an app bundle (e.g. `swift run`).
    private let isBundled = Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"

    var body: some View {
        Section("Notifications") {
            Toggle("Menu bar icon", isOn: $showMenuBarItem)
            Toggle("Enable notifications", isOn: $isEnabled)
            Group {
                Toggle("A task is completed", isOn: $taskCompleted)
                Toggle("A task changes status", isOn: $taskStatus)
                Toggle("An agent has finished and waits for a task", isOn: $agentFinished)
                Toggle("Requests for input, approvals, and agent messages", isOn: $attention)
                Toggle("Blocked tasks and agent failures", isOn: $critical)
                Toggle("Resource and usage limit warnings", isOn: $resources)
                Picker("Warn at quota usage", selection: $usageThreshold) {
                    ForEach([75, 80, 90, 95, 100], id: \.self) { Text("\($0)%").tag($0) }
                }
                .disabled(!resources)
                Toggle("Play sound", isOn: $sound)
            }
            .disabled(!isEnabled)
            LabeledContent("macOS permission") {
                Label(permissionTitle, systemImage: permissionIcon)
                    .foregroundStyle(.secondary)
            }
            if permission == .denied {
                HStack {
                    Spacer()
                    Button("Open System Settings…") { openSystemSettings() }
                }
            }
        }
        .task { await refreshPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshPermission() }
        }
    }

    private var permissionTitle: String {
        guard isBundled else { return "Unavailable outside the app bundle" }
        return switch permission {
        case nil: "Checking…"
        case .denied: "Denied"
        case .notDetermined: "Not requested yet"
        default: "Allowed"
        }
    }

    private var permissionIcon: String {
        guard isBundled else { return "minus.circle" }
        return switch permission {
        case nil, .notDetermined: "questionmark.circle"
        case .denied: "exclamationmark.triangle"
        default: "checkmark.circle"
        }
    }

    private func refreshPermission() async {
        guard isBundled else { return }
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct HistorySettings: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.showHistoryInSidebar) private var showHistory = false
    @AppStorage(Preferences.recordCommands) private var recordCommands = true
    @AppStorage(Preferences.saveOutput) private var saveOutput = true
    @AppStorage(Preferences.outputLimitMB) private var outputLimitMB = 5
    @AppStorage(Preferences.historyRetentionDays) private var retentionDays = 0
    @AppStorage(Preferences.projectsDirectory) private var projectsDirectory = NSHomeDirectory()

    var body: some View {
        // docs/mockups/17-history.png
        Form {
            Section {
                DirectoryField(title: "Projects folder", path: $projectsDirectory)
            } header: {
                Text("Projects")
            } footer: {
                Text("New projects are created here, and the Projects list in the sidebar comes from it.")
            }
            Section {
                Toggle("Show history in the sidebar", isOn: $showHistory)
                    .help("History keeps being recorded while it is hidden.")
                Toggle("Record commands", isOn: $recordCommands)
                Toggle("Save terminal output on close", isOn: $saveOutput)
                Stepper("At most \(outputLimitMB) MB of output per session", value: $outputLimitMB, in: 1...50)
                    .disabled(!saveOutput)
                Picker("Keep history", selection: $retentionDays) {
                    Text("Forever").tag(0)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("A year").tag(365)
                }
            } header: {
                Text("Session history")
            } footer: {
                Label("History stays on this Mac. Commands and terminal output may contain passwords or other sensitive information: turn recording off if that matters.",
                      systemImage: "lock")
            }
            Section {
                Button("Show History Folder in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([HistoryRecorder.supportDirectory])
                }
                Button("Clear History…", role: .destructive) {
                    confirming = true
                }
                .disabled(store.history.isEmpty)
            }
        }
        .formStyle(.grouped)
        .onChange(of: projectsDirectory) { store.reloadProjects() }
        .alert("Clear all history?", isPresented: $confirming) {
            Button("Clear", role: .destructive) { store.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(Format.count(store.history.count, "closed session", "closed sessions")) will be deleted with their commands, agent actions and saved output. Open sessions stay.")
        }
    }

    @State private var confirming = false
}
