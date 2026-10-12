import AppKit
import AshCore
import SwiftUI

/// ⌘⇧A: pick an agent preset and a folder, start it.
struct AgentLaunchSheet: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var presetID = AgentCatalog.defaultPreset.id
    @State private var directory = ""
    @State private var prompt = ""
    @State private var inCurrentSession = false
    @State private var useWorktree = false
    @State private var branch = "agent/" + Date().formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)", timeZone: .current, calendar: .current))
    @State private var error: String?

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
            Toggle("В активной сессии", isOn: $inCurrentSession)
                .disabled(!store.canRunInActiveSession || useWorktree)
                .help(store.canRunInActiveSession ? "Команда будет введена в активную сессию"
                      : "В активной сессии сейчас что-то работает — агент откроется в новой")
            Toggle("В отдельном git worktree", isOn: $useWorktree)
                .help("Новая ветка и папка рядом с репозиторием: агенты не мешают друг другу и вашей работе.")
            if useWorktree {
                TextField("Ветка", text: $branch)
                Text("Папка: \(Format.abbreviatePath(directory))-\(GitInspector.branchName(branch).replacingOccurrences(of: "/", with: "-"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .navigationTitle("Запустить агента")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Запустить") { launch() }
                .disabled(directory.isEmpty)
            }
        }
        .onAppear {
            directory = store.currentDirectory
            inCurrentSession = store.canRunInActiveSession
        }
    }

    private func launch() {
        var target = directory
        if useWorktree {
            do {
                target = try GitInspector.addWorktree(repository: directory, branch: branch)
            } catch {
                self.error = String(describing: error)
                return
            }
        }
        store.launch(preset, in: target, prompt: prompt, inCurrentSession: inCurrentSession && !useWorktree)
        dismiss()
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
                    .onAppear {
                        if let parent = store.newProjectParent { request.parentDirectory = parent }
                        store.newProjectParent = nil
                    }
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
