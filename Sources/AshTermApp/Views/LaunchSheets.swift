import AppKit
import SwiftUI

/// ⌘⇧A: pick an agent preset and a folder, start it.
struct AgentLaunchSheet: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var presetID = AgentCatalog.defaultPreset.id
    @State private var directory = ""
    @State private var prompt = ""
    @State private var inCurrentSession = false

    private var preset: AgentPreset { AgentCatalog.preset(id: presetID) ?? AgentCatalog.defaultPreset }

    var body: some View {
        Form {
            Picker("Агент", selection: $presetID) {
                ForEach(AgentCatalog.presets) { preset in
                    Text(preset.title).tag(preset.id)
                }
            }
            if !AgentCatalog.isInstalled(preset.executable) {
                Label("`\(preset.executable)` не найден. Установите Claude Code: npm i -g @anthropic-ai/claude-code",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }
            DirectoryField(title: "Папка", path: $directory)
            if !RecentProjects.all.isEmpty {
                Picker("Недавние", selection: $directory) {
                    ForEach(RecentProjects.all, id: \.self) { path in
                        Text(Format.abbreviatePath(path)).tag(path)
                    }
                }
            }
            if preset.acceptsPrompt {
                TextField("Первое задание (необязательно)", text: $prompt, axis: .vertical)
                    .lineLimit(3...6)
            }
            Toggle("В текущей сессии", isOn: $inCurrentSession)
                .disabled(store.selected == nil)
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .navigationTitle("Запустить агента")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Запустить") {
                    store.launch(preset, in: directory, prompt: prompt, inCurrentSession: inCurrentSession)
                    dismiss()
                }
                .disabled(directory.isEmpty)
            }
        }
        .onAppear { directory = store.currentDirectory }
    }
}

/// ⌘⇧N: create a project folder and start an agent in it.
struct NewProjectSheet: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var request = ProjectRequest(
        parentDirectory: UserDefaults.standard.string(forKey: Preferences.projectsDirectory) ?? NSHomeDirectory()
    )
    @State private var presetID = AgentCatalog.defaultPreset.id
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Название", text: $request.name, prompt: Text("my-app"))
                DirectoryField(title: "Где создать", path: $request.parentDirectory)
                if !request.name.isEmpty {
                    LabeledContent("Папка", value: Format.abbreviatePath(request.directory))
                        .foregroundStyle(.secondary)
                }
            }
            Section("Заготовка") {
                Picker("Шаблон", selection: $request.template) {
                    ForEach(ProjectTemplate.allCases) { Text($0.title).tag($0) }
                }
                Toggle("git init и .gitignore", isOn: $request.initializeGit)
                Toggle("README.md", isOn: $request.createReadme)
            }
            Section("Агент") {
                Picker("Запустить", selection: $presetID) {
                    Text("Не запускать").tag("")
                    ForEach(AgentCatalog.presets.filter(\.acceptsPrompt)) { Text($0.title).tag($0.id) }
                }
                if !presetID.isEmpty {
                    TextField("Первое задание (необязательно)", text: $request.prompt,
                              prompt: Text("Например: сделай CLI, который…"), axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540)
        .navigationTitle("Новый проект")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Создать") { create() }
                    .disabled(request.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func create() {
        request.preset = AgentCatalog.preset(id: presetID)
        do {
            try store.createProject(request)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct DirectoryField: View {
    let title: String
    @Binding var path: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(Format.abbreviatePath(path))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(.secondary)
                Button("Выбрать…") { choose() }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: path)
        if panel.runModal() == .OK, let url = panel.url { path = url.path }
    }
}

struct SettingsView: View {
    @AppStorage(Preferences.notifyAgentFinished) private var notifyAgentFinished = true
    @AppStorage(Preferences.notifyAttention) private var notifyAttention = true
    @AppStorage(Preferences.sessionBudgetUSD) private var sessionBudget = 0.0
    @AppStorage(Preferences.projectsDirectory) private var projectsDirectory = NSHomeDirectory()

    var body: some View {
        Form {
            Section("Уведомления") {
                Toggle("Агент закончил и ждёт задания", isOn: $notifyAgentFinished)
                Toggle("Программа просит внимания (звонок, запрос подтверждения)", isOn: $notifyAttention)
            }
            Section {
                TextField("Бюджет сессии, $", value: $sessionBudget, format: .number.precision(.fractionLength(0...2)))
            } header: {
                Text("Бюджет")
            } footer: {
                Text("Уведомить, когда агенты одной сессии потратят больше, по API-ценам. 0 — без бюджета.")
            }
            Section("Проекты") {
                DirectoryField(title: "Папка для новых проектов", path: $projectsDirectory)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
    }
}
