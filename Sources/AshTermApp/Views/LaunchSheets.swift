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
            AgentPicker(title: "Agent", selection: $presetID)
            AgentPresetOptions(preset: preset)
            DirectoryField(title: "Folder", path: $directory)
            if !RecentProjects.all.isEmpty {
                Picker("Recent", selection: $directory) {
                    ForEach(RecentProjects.all, id: \.self) { path in
                        Text(Format.abbreviatePath(path)).tag(path)
                    }
                }
            }
            if preset.acceptsPrompt {
                TextField("First task (optional)", text: $prompt, axis: .vertical)
                    .lineLimit(3...6)
            }
            Toggle("In the active session", isOn: $inCurrentSession)
                .disabled(!store.canRunInActiveSession || useWorktree)
                .help(store.canRunInActiveSession ? "The command will be typed into the active session"
                      : "Something is running in the active session: the agent will open in a new one")
            Toggle("In a separate git worktree", isOn: $useWorktree)
                .help("A new branch and folder next to the repository: agents do not get in your way or each other's.")
            if useWorktree {
                TextField("Branch", text: $branch)
                Text("Folder: \(Format.abbreviatePath(directory))-\(GitInspector.branchName(branch).replacingOccurrences(of: "/", with: "-"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .navigationTitle("Launch Agent")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Launch") { launch() }
                .disabled(directory.isEmpty)
            }
        }
        .onAppear {
            directory = store.currentDirectory
            inCurrentSession = store.canRunInActiveSession
            if let id = store.launchPresetID { presetID = id }
            store.launchPresetID = nil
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
    @AppStorage(Preferences.newProjectPresetID) private var presetID = AgentCatalog.defaultPreset.id
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $request.name, prompt: Text("my-app"))
                    .onAppear {
                        if let parent = store.newProjectParent { request.parentDirectory = parent }
                        store.newProjectParent = nil
                    }
                DirectoryField(title: "Create in", path: $request.parentDirectory)
                if !request.name.isEmpty {
                    LabeledContent("Folder", value: Format.abbreviatePath(request.directory))
                        .foregroundStyle(.secondary)
                }
            }
            Section("Starter") {
                Picker("Template", selection: $request.template) {
                    ForEach(ProjectTemplate.allCases) { Text($0.title).tag($0) }
                }
                Toggle("git init and .gitignore", isOn: $request.initializeGit)
                Toggle("README.md", isOn: $request.createReadme)
            }
            Section("Agent") {
                AgentPicker(title: "Launch", selection: $presetID, allowsNone: true, startingWithPrompt: true)
                if let preset = AgentCatalog.preset(id: presetID) {
                    AgentPresetOptions(preset: preset)
                }
                if !presetID.isEmpty {
                    TextField("First task (optional)", text: $request.prompt,
                              prompt: Text("For example: build a CLI that…"), axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540)
        .navigationTitle("New Project")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") { create() }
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

/// Menu items for every preset, under a heading per maker.
struct AgentPresetMenuItems: View {
    var startingWithPrompt = false
    let action: (AgentPreset) -> Void

    var body: some View {
        ForEach(AgentFamily.allCases, id: \.self) { family in
            let presets = AgentCatalog.presets(in: family, startingWithPrompt: startingWithPrompt)
            if !presets.isEmpty {
                Section(family.title) {
                    ForEach(presets) { preset in Button(preset.title) { action(preset) } }
                }
            }
        }
    }
}

/// Agents grouped by maker: Claude Code, local models, OpenAI, Google.
struct AgentPicker: View {
    let title: String
    @Binding var selection: String
    var allowsNone = false
    /// Only presets that can take a first task (new projects).
    var startingWithPrompt = false

    var body: some View {
        Picker(title, selection: $selection) {
            if allowsNone {
                Text("Don't launch").tag("")
                Divider()
            }
            ForEach(AgentFamily.allCases, id: \.self) { family in
                let presets = AgentCatalog.presets(in: family, startingWithPrompt: startingWithPrompt)
                if !presets.isEmpty {
                    Section(family.title) {
                        ForEach(presets) { Text($0.title).tag($0.id) }
                    }
                }
            }
        }
        .onAppear {
            // A preset remembered from an older version may be gone.
            if !selection.isEmpty, AgentCatalog.preset(id: selection) == nil { selection = AgentCatalog.defaultPreset.id }
        }
    }
}

/// Model choice for local presets and a warning when the agent cannot start.
struct AgentPresetOptions: View {
    let preset: AgentPreset
    @AppStorage(Preferences.localModelName) private var model = ""

    var body: some View {
        if preset.usesLocalModel {
            LocalModelField()
        }
        if let warning = preset.fullAccessWarning {
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        // `model` is observed so the warning goes away as soon as one is picked.
        if let problem = preset.problem {
            Label(problem, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .font(.callout)
                .textSelection(.enabled)
        }
    }
}

/// Server address stays in Settings; here only the model, picked from what the server offers.
struct LocalModelField: View {
    @AppStorage(Preferences.useBuiltinUzuServer) private var useBuiltinUzuServer = false
    @AppStorage(Preferences.localModelName) private var model = ""
    @AppStorage(Preferences.localModelServer) private var server = LocalModels.defaultServer
    @State private var available: [String] = []
    @State private var status: String?

    var body: some View {
        LabeledContent("Model") {
            HStack {
                TextField("Model", text: $model, prompt: Text("qwen3-coder"))
                    .labelsHidden()
                if !available.isEmpty {
                    Menu {
                        ForEach(available, id: \.self) { name in
                            Button(name) { model = name }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Models of \(server)")
                }
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await reload() } }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Ask \(server) for its models")
            }
        }
        .task(id: "\(useBuiltinUzuServer)|\(server)") {
            await LocalModels.syncBuiltinServer()
            await reload()
        }
        if let status {
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func reload() async {
        do {
            available = try await LocalModels.fetch(server: LocalModels.server)
            status = available.isEmpty ? "The server has no models. Download one: ollama pull qwen3-coder" : nil
            if model.isEmpty, let first = available.first { model = first }
        } catch {
            available = []
            status = "The server \(LocalModels.server) does not respond. Start Ollama or LM Studio; the address is in Settings → Agents."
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
                Button("Choose…") { choose() }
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
