import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            TerminalSettings()
                .tabItem { Label("Terminal", systemImage: "terminal") }
            AgentSettings()
                .tabItem { Label("Agents", systemImage: "sparkles") }
            RolesView()
                .frame(height: 560)
                .tabItem { Label("Roles", systemImage: "person.2") }
            HistorySettings()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
            RemoteSettingsView()
                .tabItem { Label("Remote", systemImage: "iphone") }
        }
        .frame(width: 540)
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
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $themeID) {
                    Text("System (light or dark)").tag(ThemeLibrary.systemID)
                    ForEach(ThemeLibrary.builtIn) { Text($0.name).tag($0.id) }
                    if !imported.isEmpty {
                        Divider()
                        ForEach(imported) { Text($0.name).tag($0.id) }
                    }
                }
                HStack {
                    Spacer()
                    Button("Import iTerm2 Theme…") { importTheme() }
                }
                if let importError {
                    Text(importError).foregroundStyle(.red).font(.callout)
                }
            }
            Section("Font") {
                Picker("Font", selection: $fontName) {
                    ForEach(fonts, id: \.self) { Text($0).tag($0) }
                }
                Stepper("Size: \(Int(fontSize)) pt", value: $fontSize, in: 9...28, step: 1)
            }
            Section("Cursor and Keyboard") {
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
                importError = "Could not read \(url.lastPathComponent)."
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
    @AppStorage(Preferences.notifyAgentFinished) private var notifyAgentFinished = true
    @AppStorage(Preferences.notifyAttention) private var notifyAttention = true
    @AppStorage(Preferences.sessionBudgetUSD) private var sessionBudget = 0.0
    @AppStorage(Preferences.dailyBudgetUSD) private var dailyBudget = 0.0
    @AppStorage(Preferences.projectsDirectory) private var projectsDirectory = NSHomeDirectory()
    @AppStorage(Preferences.showMenuBarItem) private var showMenuBarItem = true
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
                Text("Standing Instructions for Agents")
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
                Text("Local Models")
            } footer: {
                Text("The “local model” presets run Claude Code or Codex against this server, without your login and free of charge. Ollama 0.14+: http://localhost:11434, LM Studio: http://localhost:1234 (Codex uses these standard addresses). Code work needs a model with tool support and a context of 32k or more, for example qwen3-coder or gpt-oss.")
            }
            Section {
                Toggle("Claude", isOn: $showClaude)
                Toggle("Codex", isOn: $showCodex)
                Toggle("Gemini", isOn: $showGemini)
            } header: {
                Text("Sidebar Limits")
            } footer: {
                Text("Shows usage reported by Claude Code in ashTerm, local Codex session logs and Gemini CLI. Run /stats in Gemini to show its daily quota. Hover over a row for reset times.")
            }
            Section("Notifications") {
                Toggle("Menu bar icon", isOn: $showMenuBarItem)
                Toggle("An agent has finished and waits for a task", isOn: $notifyAgentFinished)
                Toggle("A program asks for attention (bell, confirmation request)", isOn: $notifyAttention)
            }
            Section {
                TextField("Session budget, $", value: $sessionBudget, format: .number.precision(.fractionLength(0...2)))
                TextField("Daily budget, $", value: $dailyBudget, format: .number.precision(.fractionLength(0...2)))
            } header: {
                Text("Budget")
            } footer: {
                Text("Notify when agents spend more, at API prices. 0 means no budget.")
            }
            Section {
                DirectoryField(title: "Projects folder", path: $projectsDirectory)
            } header: {
                Text("Projects")
            } footer: {
                Text("New projects are created here, and the “Projects” list in the sidebar comes from it.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: projectsDirectory) { store.reloadProjects() }
    }
}

private struct HistorySettings: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.showHistoryInSidebar) private var showHistory = false
    @AppStorage(Preferences.recordCommands) private var recordCommands = true
    @AppStorage(Preferences.saveOutput) private var saveOutput = true
    @AppStorage(Preferences.outputLimitMB) private var outputLimitMB = 5
    @AppStorage(Preferences.historyRetentionDays) private var retentionDays = 0

    var body: some View {
        Form {
            Section {
                Toggle("Show history in the sidebar", isOn: $showHistory)
            } footer: {
                Text("History keeps being recorded while it is hidden.")
            }
            Section {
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
            } footer: {
                Text("History is kept only on this Mac. Output and commands may contain passwords and keys: turn recording off if that matters.")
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
        .alert("Clear all history?", isPresented: $confirming) {
            Button("Clear", role: .destructive) { store.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(Format.count(store.history.count, "closed session", "closed sessions")) will be deleted with their commands, agent actions and saved output. Open sessions stay.")
        }
    }

    @State private var confirming = false
}
