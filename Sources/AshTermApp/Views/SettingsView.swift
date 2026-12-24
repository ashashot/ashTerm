import AppKit
import AshCore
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
            case .notifications: SettingsPageView("Notifications") { NotificationsSettings() }
            case .history: SettingsPageView("History") { HistorySettings() }
            case .remote: SettingsPageView("Remote") { RemoteSettingsView() }
            }
        }
        .frame(minWidth: 760, idealWidth: 820, minHeight: 560, idealHeight: 640)
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, terminal, agents, roles, notifications, history, remote

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .terminal: "Terminal"
        case .agents: "Agents"
        case .roles: "Roles"
        case .notifications: "Notifications"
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
        case .notifications: "bell"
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
    @AppStorage(Preferences.showMenuBarItem) private var showMenuBarItem = true

    var body: some View {
        Form {
            Toggle("Menu bar icon", isOn: $showMenuBarItem)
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
                TextField("Server", text: $localModelServer, prompt: Text(LocalModels.defaultServer))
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

/// Which events notify the user, separately on this Mac and on the paired iPhone.
private struct NotificationsSettings: View {
    @AppStorage(NotificationChannel.mac.enabledKey) private var macEnabled = true
    @AppStorage(NotificationChannel.phone.enabledKey) private var phoneEnabled = true
    @AppStorage(NotificationCategory.usageLimit.key(on: .mac)) private var usageLimit = true
    @AppStorage(Preferences.notifyUsageThreshold) private var usageThreshold = 90
    @AppStorage(Preferences.notificationSound) private var sound = true
    @AppStorage(Preferences.remoteEnabled) private var remoteEnabled = false
    @State private var permission: UNAuthorizationStatus?

    // UNUserNotificationCenter crashes outside an app bundle (e.g. `swift run`).
    private let isBundled = Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"

    var body: some View {
        Form {
            Section {
                Toggle("Notifications on this Mac", isOn: $macEnabled)
                Toggle("Play sound", isOn: $sound).disabled(!macEnabled)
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
                Toggle("Notifications on iPhone", isOn: $phoneEnabled).disabled(!remoteEnabled)
            } footer: {
                if !remoteEnabled {
                    Text("To notify an iPhone, allow control from a phone in Settings → Remote.")
                }
            }
            Section {
                row(.taskCompleted, "A task is completed")
                row(.taskStatusChanged, "A task moves to To do or In progress")
                row(.taskBlocked, "A task is blocked")
            } header: {
                NotificationColumns(title: "Tasks")
            }
            Section {
                row(.attention, "An agent needs your input or approval")
                row(.agentMessage, "An agent sends you a message")
                row(.agentFinished, "An agent has finished and waits for a task")
                row(.agentFailure, "An agent stops with an error or cannot resume")
            } header: {
                NotificationColumns(title: "Agents")
            }
            Section {
                row(.serviceFailure, "A service stops with an error")
            } header: {
                NotificationColumns(title: "Services")
            }
            Section {
                row(.usageLimit, "A usage limit is close or an agent changes models because of it")
                Picker("Warn at quota usage", selection: $usageThreshold) {
                    ForEach([75, 80, 90, 95, 100], id: \.self) { Text("\($0)%").tag($0) }
                }
                .disabled(!macEnabled || !usageLimit)
                row(.budget, "A budget is reached")
            } header: {
                NotificationColumns(title: "Limits and budgets")
            } footer: {
                Text("A dash means the event is not sent to the iPhone.")
            }
        }
        .formStyle(.grouped)
        .task { await refreshPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshPermission() }
        }
    }

    private func row(_ category: NotificationCategory, _ title: LocalizedStringKey) -> some View {
        NotificationRow(category: category, title: title, macEnabled: macEnabled,
                        phoneEnabled: phoneEnabled && remoteEnabled)
    }

    private var permissionTitle: LocalizedStringKey {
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

/// Section header with the headings of the two switch columns below it.
private struct NotificationColumns: View {
    static let width: CGFloat = 56
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 0) {
            Text(title)
            Spacer()
            // Every switch names its device itself.
            Group {
                Text(verbatim: "Mac").frame(width: Self.width)
                Text(verbatim: "iPhone").frame(width: Self.width)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }
}

/// One event with its switch for the Mac and, where it is sent there, for the iPhone.
private struct NotificationRow: View {
    let category: NotificationCategory
    let title: LocalizedStringKey
    let macEnabled: Bool
    let phoneEnabled: Bool
    @AppStorage private var mac: Bool
    @AppStorage private var phone: Bool

    init(category: NotificationCategory, title: LocalizedStringKey, macEnabled: Bool, phoneEnabled: Bool) {
        self.category = category
        self.title = title
        self.macEnabled = macEnabled
        self.phoneEnabled = phoneEnabled
        _mac = AppStorage(wrappedValue: true, category.key(on: .mac))
        _phone = AppStorage(wrappedValue: true, category.key(on: .phone))
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 0) {
                toggle($mac, device: "Mac").disabled(!macEnabled)
                if category.channels.contains(.phone) {
                    toggle($phone, device: "iPhone").disabled(!phoneEnabled)
                } else {
                    Text(verbatim: "–")
                        .foregroundStyle(.tertiary)
                        .frame(width: NotificationColumns.width)
                        .accessibilityHidden(true)
                }
            }
        } label: {
            Text(title)
        }
    }

    private func toggle(_ isOn: Binding<Bool>, device: String) -> some View {
        Toggle(isOn: isOn) { Text("\(Text(title)), \(Text(verbatim: device))") }
            .labelsHidden()
            .toggleStyle(.checkbox)
            .frame(width: NotificationColumns.width)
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
