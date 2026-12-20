import AppKit
import AshCore
import SwiftUI

/// ⌘⇧A: pick an agent preset and a folder, start it (docs/mockups/09-launch.png).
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
        SheetScaffold(title: "Launch agent", icon: "apple.terminal", primaryTitle: "Launch",
                      primaryDisabled: directory.isEmpty || (useWorktree && branch.trimmingCharacters(in: .whitespaces).isEmpty),
                      primary: launch) {
            SheetRow("Agent") {
                AgentPicker(title: "Agent", selection: $presetID).labelsHidden()
            }
            AgentPresetOptions(preset: preset)
            if !RecentProjects.all.isEmpty {
                SheetRow("Recent folders") {
                    Picker("Recent folders", selection: Binding(
                        get: { RecentProjects.all.contains(directory) ? directory : "" },
                        set: { if !$0.isEmpty { directory = $0 } }
                    )) {
                        Text("Other folder").tag("")
                        Divider()
                        ForEach(RecentProjects.all, id: \.self) { path in
                            Text(URL(fileURLWithPath: path).lastPathComponent).tag(path)
                        }
                    }
                    .labelsHidden()
                }
            }
            SheetRow("Directory") { DirectoryField(title: "Directory", path: $directory).labelsHidden() }
            if preset.acceptsPrompt {
                SheetRow("First task") {
                    TextField("First task", text: $prompt, prompt: Text("Optional"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(1...6)
                }
            }
            Divider()
            SheetToggle("In the active session", isOn: $inCurrentSession,
                        help: store.canRunInActiveSession ? "The command will be typed into the active session"
                            : "Something is running in the active session: the agent will open in a new one")
                .disabled(!store.canRunInActiveSession || useWorktree)
            SheetToggle("Use a separate Git worktree", isOn: $useWorktree,
                        help: "A new branch and a folder inside the project (.worktrees): agents do not get in your way or each other's.")
                .disabled(inCurrentSession)
            if useWorktree {
                SheetRow("Branch") {
                    TextField("Branch", text: $branch).labelsHidden()
                }
                SheetNote(Format.abbreviatePath(GitInspector.worktreePath(repositoryRoot: directory, branch: branch)))
            }
            if let error { SheetError(error) }
        }
        .onAppear {
            directory = store.currentDirectory
            inCurrentSession = store.canRunInActiveSession
            if let id = store.launchPresetID { presetID = id }
            store.launchPresetID = nil
        }
        // The two places are mutually exclusive (docs/mockups/SPEC-2.0.md).
        .onChange(of: useWorktree) { if useWorktree { inCurrentSession = false } }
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

/// ⌘⇧N: create a project folder and start an agent in it (docs/mockups/08-new-project.png).
struct NewProjectSheet: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var request = ProjectRequest(
        parentDirectory: UserDefaults.standard.string(forKey: Preferences.projectsDirectory) ?? NSHomeDirectory()
    )
    @AppStorage(Preferences.newProjectPresetID) private var presetID = AgentCatalog.defaultPreset.id
    @AppStorage(Preferences.newProjectRoleID) private var roleID = RoleCatalog.builtin[0].id
    @State private var prompt = ""
    @State private var createdDirectory: String?
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    var body: some View {
        SheetScaffold(title: "New project", icon: "folder.badge.plus",
                      primaryTitle: createdDirectory == nil ? "Create" : "Start session",
                      primaryDisabled: request.projectName.isEmpty,
                      primary: create) {
            Group {
                SheetRow("Name") {
                    TextField("Name", text: $request.name, prompt: Text("my-app"))
                        .labelsHidden()
                        .focused($nameFocused)
                }
                SheetRow("Create in") { DirectoryField(title: "Create in", path: $request.parentDirectory).labelsHidden() }
                SheetNote("Choosing another folder does not replace your main projects folder.")
                if !request.projectName.isEmpty {
                    SheetNote(Format.abbreviatePath(request.directory))
                }
                Divider()
                SheetRow("Template") {
                    Picker("Template", selection: $request.template) {
                        ForEach(ProjectTemplate.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
                SheetToggle("Initialize Git and add .gitignore", isOn: $request.initializeGit)
                SheetToggle("Create README.md", isOn: $request.createReadme)
            }
            .disabled(createdDirectory != nil)
            Divider()
            SheetRow("Agent") {
                AgentPicker(title: "Agent", selection: $presetID, allowsNone: true, startingWithPrompt: true)
                    .labelsHidden()
            }
            if let preset = AgentCatalog.preset(id: presetID) {
                SheetRow("Role") {
                    Picker("Role", selection: $roleID) {
                        ForEach(store.roles) { role in
                            Label(role.title, systemImage: role.icon).tag(role.id)
                        }
                    }
                    .labelsHidden()
                }
                SheetNote(InterfaceLanguage.current.text("The first agent joins the Main room."))
                AgentPresetOptions(preset: preset)
                SheetRow("First task") {
                    TextField("First task", text: $prompt,
                              prompt: Text("For example: build a CLI that…"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(1...8)
                }
            }
            if let error { SheetError(error) }
        }
        .onAppear {
            if let parent = store.newProjectParent { request.parentDirectory = parent }
            store.newProjectParent = nil
            if !presetID.isEmpty, AgentCatalog.preset(id: presetID)?.acceptsPrompt != true {
                presetID = AgentCatalog.defaultPreset.id
            }
            if store.role(id: roleID) == nil { roleID = RoleCatalog.builtin[0].id }
            nameFocused = true
        }
    }

    private func create() {
        error = nil
        let preset = AgentCatalog.preset(id: presetID)
        if let problem = preset?.problem {
            error = problem
            return
        }
        do {
            let directory = try createdDirectory ?? store.createProject(request)
            createdDirectory = directory
            let setup = request.template.setupCommand(projectName: request.projectName)
            if let preset {
                let role = store.role(id: roleID) ?? RoleCatalog.builtin[0]
                let name = RoomStore.uniqueName(project: directory, base: role.id)
                _ = try store.addAgent(project: directory, roomID: Room.mainID, role: role, name: name,
                                       preset: preset, prompt: prompt, directory: directory, setupCommand: setup,
                                       canRun: { $0 == preset.executable && store.canLaunch($0, project: directory) })
            } else {
                try store.startNewProjectSession(in: directory, setup: setup)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Sheet layout of 2.0

/// A 2.0 sheet (docs/mockups/08–12): icon tile and title, the fields in a scrolling body, and
/// Cancel with the primary action pinned at the bottom. Escape cancels, Return runs the primary.
struct SheetScaffold<Content: View>: View {
    let title: LocalizedStringKey
    let icon: String
    let primaryTitle: LocalizedStringKey
    var primaryDisabled = false
    var primaryRole: ButtonRole?
    let primary: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: DesignTokens.Radius.card))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(DesignTokens.Spacing.lg)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) { content }
                    .padding(DesignTokens.Spacing.lg)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .frame(height: min(max(contentHeight, 120), 560))
            Divider()
            HStack(spacing: DesignTokens.Spacing.sm) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(primaryTitle, role: primaryRole, action: primary)
                    .keyboardShortcut(primaryRole == .destructive ? nil : .defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(primaryDisabled)
            }
            .controlSize(.large)
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .padding(.vertical, DesignTokens.Spacing.md)
        }
        .font(.system(size: DesignTokens.TextSize.body))
        .frame(width: 560)
    }
}

/// A label on the left and its field on the right.
struct SheetRow<Field: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder var field: Field

    init(_ label: LocalizedStringKey, @ViewBuilder field: () -> Field) {
        self.label = label
        self.field = field()
    }

    var body: some View {
        // The sheet has a fixed width, so the label column always fits; long values truncate.
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.md) {
            Text(label).frame(width: 150, alignment: .leading)
            field.frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.large)
    }
}

/// A switch with its label on the left, as in the 2.0 sheets.
struct SheetToggle: View {
    let label: LocalizedStringKey
    @Binding var isOn: Bool
    var help: LocalizedStringKey?

    init(_ label: LocalizedStringKey, isOn: Binding<Bool>, help: LocalizedStringKey? = nil) {
        self.label = label
        _isOn = isOn
        self.help = help
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(label).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .help(help ?? label)
    }
}

/// Secondary text under the field column: the resulting path and similar.
struct SheetNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: DesignTokens.TextSize.metadata))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(text)
            .padding(.leading, 150 + DesignTokens.Spacing.md)
    }
}

/// A warning symbol and the reason, wrapping, next to the form; the user's input stays.
struct SheetError: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .foregroundStyle(DesignTokens.danger)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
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
    let title: LocalizedStringKey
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
    @AppStorage(Preferences.localModelName) private var model = ""
    @AppStorage(Preferences.localModelServer) private var server = LocalModels.defaultServer
    @State private var available: [String] = []
    @State private var status: String?
    @State private var failed = false
    @State private var loading = false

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
        .task(id: server) { await reload() }
        // The error pattern of docs/mockups/25-error.png, inline: the form and its values stay.
        if failed {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(DesignTokens.Status.attention)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("Couldn’t load models").fontWeight(.medium)
                    if let status {
                        Text(status)
                            .font(.system(size: DesignTokens.TextSize.metadata))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: DesignTokens.Spacing.xs)
                Button(loading ? "Trying…" : "Try again") { Task { await reload() } }
                    .disabled(loading)
            }
            .accessibilityElement(children: .combine)
        } else if let status {
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            available = try await LocalModels.fetch(server: LocalModels.server)
            failed = false
            status = available.isEmpty ? "The server has no models. Download one: ollama pull qwen3-coder" : nil
            if model.isEmpty, let first = available.first { model = first }
        } catch {
            available = []
            failed = true
            status = "The server \(LocalModels.server) does not respond. Start Ollama or LM Studio, or check the server address in Settings → Agents."
        }
    }
}

struct DirectoryField: View {
    let title: LocalizedStringKey
    @Binding var path: String

    var body: some View {
        LabeledContent(title) {
            Button(action: choose) {
                HStack {
                    Text(Format.abbreviatePath(path))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: DesignTokens.Spacing.xs)
                    Image(systemName: "folder").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .help("\(path) · Choose another folder")
            .accessibilityLabel("\(Text(title)): \(path). Choose…")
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
