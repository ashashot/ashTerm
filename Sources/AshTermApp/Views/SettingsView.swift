import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            TerminalSettings()
                .tabItem { Label("Терминал", systemImage: "terminal") }
            AgentSettings()
                .tabItem { Label("Агенты", systemImage: "sparkles") }
            RolesView()
                .frame(height: 560)
                .tabItem { Label("Роли", systemImage: "person.2") }
            HistorySettings()
                .tabItem { Label("История", systemImage: "clock.arrow.circlepath") }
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
    @AppStorage(Preferences.restoreSessions) private var restoreSessions = true
    @State private var imported = ThemeLibrary.imported
    @State private var importError: String?
    private let fonts = TerminalProfile.availableFonts

    var body: some View {
        Form {
            Section("Оформление") {
                Picker("Тема", selection: $themeID) {
                    Text("Системная (светлая или тёмная)").tag(ThemeLibrary.systemID)
                    ForEach(ThemeLibrary.builtIn) { Text($0.name).tag($0.id) }
                    if !imported.isEmpty {
                        Divider()
                        ForEach(imported) { Text($0.name).tag($0.id) }
                    }
                }
                HStack {
                    Spacer()
                    Button("Импортировать тему iTerm2…") { importTheme() }
                }
                if let importError {
                    Text(importError).foregroundStyle(.red).font(.callout)
                }
            }
            Section("Шрифт") {
                Picker("Шрифт", selection: $fontName) {
                    ForEach(fonts, id: \.self) { Text($0).tag($0) }
                }
                Stepper("Размер: \(Int(fontSize)) pt", value: $fontSize, in: 9...28, step: 1)
            }
            Section("Курсор и клавиатура") {
                Picker("Курсор", selection: $cursor) {
                    ForEach(CursorShape.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Мигающий курсор", isOn: $cursorBlinks)
                Toggle("Option как Meta", isOn: $optionAsMeta)
                    .help("Включите для сочетаний Emacs и Alt-клавиш в TUI. Выключено — Option вводит спецсимволы, как в Terminal.app.")
            }
            Section {
                Toggle("Восстанавливать сессии после перезапуска", isOn: $restoreSessions)
            } footer: {
                Text("Откроются те же папки, а сохранённый вывод появится над новым приглашением.")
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
                importError = "Не удалось прочитать \(url.lastPathComponent)."
            }
        }
        imported = ThemeLibrary.imported
    }
}

private struct AgentSettings: View {
    @Environment(SessionStore.self) private var store
    @AppStorage(Preferences.notifyAgentFinished) private var notifyAgentFinished = true
    @AppStorage(Preferences.notifyAttention) private var notifyAttention = true
    @AppStorage(Preferences.sessionBudgetUSD) private var sessionBudget = 0.0
    @AppStorage(Preferences.dailyBudgetUSD) private var dailyBudget = 0.0
    @AppStorage(Preferences.projectsDirectory) private var projectsDirectory = NSHomeDirectory()
    @AppStorage(Preferences.showMenuBarItem) private var showMenuBarItem = true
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
                            Text("Например: в коммитах не упоминай Claude и не добавляй Co-Authored-By. Отвечай по-русски.")
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
            } header: {
                Text("Общие пожелания агентам")
            } footer: {
                Text("Передаются Claude Code (и с локальной моделью) при каждом запуске из ashTerm: кнопка агента, ⌘⇧A, новые проекты, продолжение разговора. Действуют во всех проектах. Агент, запущенный вручную командой claude в терминале, их не получит.")
            }
            Section {
                TextField("Сервер", text: $localModelServer, prompt: Text(LocalModels.defaultServer))
                LocalModelField()
            } header: {
                Text("Claude Code с локальной моделью")
            } footer: {
                Text("Пресет «Claude Code — локальная модель» запускает claude с ANTHROPIC_BASE_URL этого сервера, без вашего логина и без оплаты. Ollama 0.14+: http://localhost:11434, LM Studio: http://localhost:1234. Для работы с кодом нужна модель с поддержкой инструментов и контекстом от 32k, например qwen3-coder или gpt-oss.")
            }
            Section("Уведомления") {
                Toggle("Значок в строке меню", isOn: $showMenuBarItem)
                Toggle("Агент закончил и ждёт задания", isOn: $notifyAgentFinished)
                Toggle("Программа просит внимания (звонок, запрос подтверждения)", isOn: $notifyAttention)
            }
            Section {
                TextField("Бюджет сессии, $", value: $sessionBudget, format: .number.precision(.fractionLength(0...2)))
                TextField("Бюджет на день, $", value: $dailyBudget, format: .number.precision(.fractionLength(0...2)))
            } header: {
                Text("Бюджет")
            } footer: {
                Text("Уведомить, когда агенты потратят больше, по API-ценам. 0 — без бюджета.")
            }
            Section {
                DirectoryField(title: "Папка проектов", path: $projectsDirectory)
            } header: {
                Text("Проекты")
            } footer: {
                Text("Здесь создаются новые проекты, и отсюда берётся список «Проекты» в боковой панели.")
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
                Toggle("Записывать команды", isOn: $recordCommands)
                Toggle("Сохранять вывод терминала при закрытии", isOn: $saveOutput)
                Stepper("Не больше \(outputLimitMB) МБ вывода на сессию", value: $outputLimitMB, in: 1...50)
                    .disabled(!saveOutput)
                Picker("Хранить историю", selection: $retentionDays) {
                    Text("Всегда").tag(0)
                    Text("30 дней").tag(30)
                    Text("90 дней").tag(90)
                    Text("Год").tag(365)
                }
            } footer: {
                Text("История хранится только на этом Mac. В выводе и командах могут оказаться пароли и ключи — отключите запись, если это важно.")
            }
            Section {
                Button("Показать папку истории в Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([HistoryRecorder.supportDirectory])
                }
                Button("Стереть историю…", role: .destructive) {
                    confirming = true
                }
                .disabled(store.history.isEmpty)
            }
        }
        .formStyle(.grouped)
        .alert("Стереть всю историю?", isPresented: $confirming) {
            Button("Стереть", role: .destructive) { store.clearHistory() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Будут удалены \(Format.count(store.history.count, "закрытая сессия", "закрытые сессии", "закрытых сессий")) с командами, действиями агентов и сохранённым выводом. Открытые сессии останутся.")
        }
    }

    @State private var confirming = false
}
