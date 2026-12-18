import AshCore
import SwiftUI

/// The roles agents can be added with: the built-in ones, which can be edited and restored,
/// and the user's own.
struct RolesView: View {
    @Environment(SessionStore.self) private var store
    @State private var editing: RoleDraft?
    @State private var error: String?

    /// In Settings the page draws its own header with New role (docs/mockups/15-roles.png).
    var showsPageHeader = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsPageHeader {
                HStack(alignment: .firstTextBaseline) {
                    Text("Roles")
                        .font(.system(size: DesignTokens.TextSize.page, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("New role") { editing = .new }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                .padding(.horizontal, DesignTokens.Spacing.lg)
                .padding(.top, DesignTokens.Spacing.lg)
            }
            Form {
                Section {
                    ForEach(store.roles) { role in
                        row(role)
                    }
                } header: {
                    Text("Changes apply to newly launched agents across all projects.")
                        .font(.system(size: DesignTokens.TextSize.body))
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                } footer: {
                    Text("Running agents got their instructions at launch. Mail rules are added automatically.")
                }
                if !showsPageHeader || error != nil {
                    Section {
                        if !showsPageHeader {
                            Button("New Role…", systemImage: "plus") { editing = .new }
                        }
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(DesignTokens.danger)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .sheet(item: $editing) { draft in
            NavigationStack { RoleEditor(draft: draft) }
                .environment(store)
        }
    }

    /// Role tile, title and summary, Edit, and the rest under the overflow menu.
    private func row(_ role: AgentRole) -> some View {
        let builtin = RoleStore.isBuiltin(role.id)
        let modified = builtin && RoleCatalog.role(id: role.id) != role
        return HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: role.icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: DesignTokens.Radius.card))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(role.title)
                        .font(.system(size: DesignTokens.TextSize.emphasizedRow, weight: .semibold))
                    if modified { tag("edited") }
                    if !builtin { tag("custom") }
                    if role.executionMode != .write { tag(role.executionMode.title.lowercased()) }
                }
                Text(role.summary)
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Edit", systemImage: "pencil") { editing = .edit(role) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(width: 32, height: 32)
                .help("Edit the role")
            Menu {
                Button("Duplicate", systemImage: "plus.square.on.square") { editing = .copy(role) }
                if modified {
                    Button("Restore Original", systemImage: "arrow.uturn.backward") { remove(role) }
                } else if !builtin {
                    Button("Delete", systemImage: "trash", role: .destructive) { remove(role) }
                }
            } label: {
                Label("Role Actions", systemImage: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
            .fixedSize()
            .frame(width: 32, height: 32)
            .help(modified ? "Duplicate, or restore the original text" : builtin ? "Duplicate the role" : "Duplicate or delete the role")
        }
        .padding(.vertical, 2)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 5)
            .background(.quaternary, in: Capsule())
    }

    private func remove(_ role: AgentRole) {
        do {
            try store.removeRole(id: role.id)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// What the editor opens with.
enum RoleDraft: Identifiable {
    case new
    case edit(AgentRole)
    case copy(AgentRole)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let role): "edit-" + role.id
        case .copy(let role): "copy-" + role.id
        }
    }
}

private struct RoleEditor: View {
    let draft: RoleDraft
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var summary = ""
    @State private var icon = "person"
    @State private var model = ""
    @State private var provider = ""
    @State private var fallbacks = ""
    @State private var effort: RoleReasoningEffort?
    @State private var capabilities = ""
    @State private var mode = RoleExecutionMode.write
    @State private var tokenBudget: Int?
    @State private var attempts = AgentRole.defaultMaxAttempts
    @State private var instructions = Self.template
    @State private var error: String?
    @State private var generation: Task<Void, Never>?
    /// The last generated draft: replacing it again needs no confirmation.
    @State private var generated: RoleGeneration.Draft?
    @State private var confirmingReplace = false

    private static let template = """
    You are …. You are responsible for:

    Do:
    -

    Don't:
    -

    Agree with the team:
    -
    """

    private static let icons = [
        "person", "building.columns", "cylinder", "macwindow", "checkmark.seal", "server.rack",
        "checklist", "book", "lock.shield", "paintbrush", "megaphone", "chart.bar",
        "cart", "globe", "iphone", "cpu", "hammer", "lightbulb",
    ]

    /// Agent families a role can prefer, by their raw values in `AgentRole.preferredProvider`.
    private static let providers: [(id: String, title: String)] = AgentFamily.allCases.map { ($0.rawValue, $0.title) }

    private static let modelSuggestions = ["sonnet", "opus", "haiku"]

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
            && !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            TextField("Title", text: $title, prompt: Text("For example: Designer"))
            HStack {
                if generation != nil {
                    ProgressView().controlSize(.small)
                    Text("Claude is writing the role…").foregroundStyle(.secondary)
                    Spacer()
                    Button("Stop") { stopGeneration() }
                } else {
                    Button("Generate from Title", systemImage: "sparkles") {
                        if hasOwnInstructions { confirmingReplace = true } else { generate() }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Claude Code (haiku) fills in the description, instructions, icon and model. Uses a little of your limits.")
                }
            }
            TextField("Description", text: $summary, prompt: Text("One line under the role picker"))
            Picker("Icon", selection: $icon) {
                ForEach(Self.icons, id: \.self) { name in
                    Image(systemName: name).tag(name)
                }
            }
            .pickerStyle(.menu)
            Section {
                Picker("Provider", selection: $provider) {
                    Text("Any").tag("")
                    ForEach(Self.providers, id: \.id) { Text($0.title).tag($0.id) }
                }
                HStack {
                    TextField("Model", text: $model, prompt: Text("Default"))
                    Menu {
                        ForEach(Self.modelSuggestions, id: \.self) { name in Button(name) { model = name } }
                        Divider()
                        Button("Default") { model = "" }
                    } label: {
                        Label("Suggested Models", systemImage: "chevron.down")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .labelStyle(.iconOnly)
                    .fixedSize()
                }
                TextField("Fallback models", text: $fallbacks, prompt: Text("opus, haiku"))
                    .help("Tried in order when the model is unavailable. Separate with commas.")
                Picker("Reasoning effort", selection: $effort) {
                    Text("Default").tag(RoleReasoningEffort?.none)
                    ForEach(RoleReasoningEffort.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
            } header: {
                Text("Model")
            } footer: {
                Text("The cheapest model that can do the job comes first; fallbacks are used only when it is unavailable.")
            }
            Section("Execution") {
                Picker("Mode", selection: $mode) {
                    ForEach(RoleExecutionMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("Required capabilities", text: $capabilities, prompt: Text("vision, browser"))
                    .help("What the model must support. Separate with commas.")
                TextField("Token budget", value: $tokenBudget, format: .number, prompt: Text("No limit"))
                    .help("Tokens one task of this role may spend. Leave empty for no limit.")
                Stepper("Attempts before escalation: \(attempts)", value: $attempts, in: 1...10)
            }
            Section {
                TextEditor(text: $instructions)
                    .font(.body)
                    .frame(minHeight: 200)
            } header: {
                HStack {
                    Text("Instructions and conditions")
                    Spacer()
                    Text("≈\(AgentRole.estimatedTokens(instructions)) tokens")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .help("Role instructions work best at 200–600 tokens: each agent gets them on every launch.")
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 720)
        .navigationTitle(heading)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(!canSave || generation != nil)
            }
        }
        .onAppear(perform: fill)
        .onDisappear { generation?.cancel() }
        .confirmationDialog("Replace your instructions with the generated ones?", isPresented: $confirmingReplace) {
            Button("Replace", role: .destructive) { generate() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var hasOwnInstructions: Bool {
        let text = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && instructions != Self.template && instructions != generated?.instructions
    }

    private func generate() {
        error = nil
        let name = title.trimmingCharacters(in: .whitespaces)
        // A description typed by the user steers the draft; a generated one does not.
        let hint = summary == generated?.summary ? "" : summary.trimmingCharacters(in: .whitespaces)
        generation = Task {
            do {
                let draft = try await RoleGenerator.generate(title: name, hint: hint, icons: Self.icons)
                try Task.checkCancellation()
                generated = draft
                if !draft.summary.isEmpty { summary = draft.summary }
                instructions = draft.instructions
                if let value = draft.icon { icon = value }
                if let value = draft.model { model = value }
                generation = nil
            } catch is CancellationError {
                // The user pressed cancel; `stopGeneration` has already reset the state.
            } catch {
                self.error = error.localizedDescription
                generation = nil
            }
        }
    }

    private func stopGeneration() {
        generation?.cancel()
        generation = nil
    }

    private var heading: String {
        if case .edit = draft { return "Edit Role" }
        return "New Role"
    }

    private func fill() {
        let source: AgentRole
        switch draft {
        case .new: return
        case .edit(let role): source = role
        case .copy(let role): source = role
        }
        if case .copy = draft { title = source.title + " — copy" } else { title = source.title }
        summary = source.summary
        icon = source.icon
        model = source.suggestedModel ?? ""
        provider = source.preferredProvider ?? ""
        fallbacks = source.fallbackModels.joined(separator: ", ")
        effort = source.reasoningEffort
        capabilities = source.requiredCapabilities.joined(separator: ", ")
        mode = source.executionMode
        tokenBudget = source.tokenBudget
        attempts = source.effectiveMaxAttempts
        instructions = source.instructions
    }

    /// "a, b,, c" → ["a", "b", "c"].
    private static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespaces)
        let id = if case .edit(let role) = draft { role.id } else { store.roleStore.freeID(for: name) }
        let trimmedModel = model.trimmingCharacters(in: .whitespaces)
        // The default stays unset, so a built-in role saved untouched is still not an edit.
        let original: AgentRole? = if case .edit(let role) = draft { role } else { nil }
        let keepsDefaultAttempts = original?.maxAttempts == nil && attempts == AgentRole.defaultMaxAttempts
        let role = AgentRole(id: id, title: name, icon: icon,
                             summary: summary.trimmingCharacters(in: .whitespaces),
                             suggestedModel: trimmedModel.isEmpty ? nil : trimmedModel,
                             instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines),
                             preferredProvider: provider.isEmpty ? nil : provider,
                             fallbackModels: Self.list(fallbacks),
                             reasoningEffort: effort,
                             requiredCapabilities: Self.list(capabilities),
                             executionMode: mode,
                             tokenBudget: tokenBudget.flatMap { $0 > 0 ? $0 : nil },
                             maxAttempts: keepsDefaultAttempts ? nil : attempts)
        do {
            try store.saveRole(role)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
