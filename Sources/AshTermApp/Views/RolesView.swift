import AshCore
import SwiftUI

/// The roles agents can be added with: the built-in ones, which can be edited and restored,
/// and the user's own.
struct RolesView: View {
    @Environment(SessionStore.self) private var store
    @State private var editing: RoleDraft?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                ForEach(store.roles) { role in
                    row(role)
                }
            } header: {
                Text("Роли агентов")
            } footer: {
                Text("Общие для всех проектов. Изменения получают агенты, добавленные после правки: работающие агенты получили инструкции при запуске. Правила переписки добавляются автоматически.")
            }
            Section {
                Button("Новая роль…", systemImage: "plus") { editing = .new }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { draft in
            NavigationStack { RoleEditor(draft: draft) }
                .environment(store)
        }
    }

    private func row(_ role: AgentRole) -> some View {
        let builtin = RoleStore.isBuiltin(role.id)
        let modified = builtin && RoleCatalog.role(id: role.id) != role
        return HStack(spacing: 8) {
            Image(systemName: role.icon)
                .foregroundStyle(.purple)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(role.title)
                    if modified { tag("изменена") }
                    if !builtin { tag("своя") }
                }
                Text(role.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Изменить", systemImage: "pencil") { editing = .edit(role) }
                .help("Изменить роль")
            Button("Дублировать", systemImage: "plus.square.on.square") { editing = .copy(role) }
                .help("Новая роль на основе этой")
            if modified {
                Button("Вернуть исходную", systemImage: "arrow.uturn.backward") { remove(role) }
                    .help("Вернуть исходный текст встроенной роли")
            } else if !builtin {
                Button("Удалить", systemImage: "trash") { remove(role) }
                    .help("Удалить роль; уже добавленные агенты продолжат работать")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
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
    @State private var instructions = Self.template
    @State private var error: String?
    @State private var generation: Task<Void, Never>?
    /// The last generated draft: replacing it again needs no confirmation.
    @State private var generated: RoleGeneration.Draft?
    @State private var confirmingReplace = false

    private static let template = """
    Ты — …. Твоя зона ответственности:

    Делай:
    -

    Не делай:
    -

    Согласуй с командой:
    -
    """

    private static let icons = [
        "person", "building.columns", "cylinder", "macwindow", "checkmark.seal", "server.rack",
        "checklist", "book", "lock.shield", "paintbrush", "megaphone", "chart.bar",
        "cart", "globe", "iphone", "cpu", "hammer", "lightbulb",
    ]

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
            && !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            TextField("Название", text: $title, prompt: Text("Например: Дизайнер"))
            HStack {
                if generation != nil {
                    ProgressView().controlSize(.small)
                    Text("Claude пишет роль…").foregroundStyle(.secondary)
                    Spacer()
                    Button("Отменить") { stopGeneration() }
                } else {
                    Button("Сгенерировать по названию", systemImage: "sparkles") {
                        if hasOwnInstructions { confirmingReplace = true } else { generate() }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Claude Code (haiku) заполнит описание, инструкции, значок и модель. Расходует немного лимитов.")
                }
            }
            TextField("Описание", text: $summary, prompt: Text("Одна строка под выбором роли"))
            Picker("Значок", selection: $icon) {
                ForEach(Self.icons, id: \.self) { name in
                    Image(systemName: name).tag(name)
                }
            }
            .pickerStyle(.menu)
            Picker("Модель", selection: $model) {
                Text("По умолчанию").tag("")
                Text("sonnet").tag("sonnet")
                Text("opus").tag("opus")
                Text("haiku").tag("haiku")
            }
            Section("Инструкции и условия") {
                TextEditor(text: $instructions)
                    .font(.body)
                    .frame(minHeight: 220)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 560)
        .navigationTitle(heading)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") { save() }.disabled(!canSave || generation != nil)
            }
        }
        .onAppear(perform: fill)
        .onDisappear { generation?.cancel() }
        .confirmationDialog("Заменить ваши инструкции сгенерированными?", isPresented: $confirmingReplace) {
            Button("Заменить", role: .destructive) { generate() }
            Button("Отмена", role: .cancel) {}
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
        if case .edit = draft { return "Изменить роль" }
        return "Новая роль"
    }

    private func fill() {
        let source: AgentRole
        switch draft {
        case .new: return
        case .edit(let role): source = role
        case .copy(let role): source = role
        }
        if case .copy = draft { title = source.title + " — копия" } else { title = source.title }
        summary = source.summary
        icon = source.icon
        model = source.suggestedModel ?? ""
        instructions = source.instructions
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespaces)
        let id = if case .edit(let role) = draft { role.id } else { store.roleStore.freeID(for: name) }
        let role = AgentRole(id: id, title: name, icon: icon,
                             summary: summary.trimmingCharacters(in: .whitespaces),
                             suggestedModel: model.isEmpty ? nil : model,
                             instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines))
        do {
            try store.saveRole(role)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
