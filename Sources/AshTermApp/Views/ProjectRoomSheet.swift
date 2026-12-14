import AppKit
import AshCore
import SwiftUI

/// A new agent for a room of a project: its role, model and first task.
struct AddAgentSheet: View {
    let projectPath: String
    @State var roomID: String
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var roleID = RoleCatalog.builtin[0].id
    @State private var presetID = "claude"
    @State private var model = ""
    @State private var agentName = ""
    @State private var prompt = ""
    @State private var useWorktree = false
    @State private var branch = "agent/" + Date().formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)", timeZone: .current, calendar: .current))
    @State private var error: String?

    @State private var managingRoles = false

    private var roomIsPaused: Bool {
        store.rooms[projectPath]?.rooms.first { $0.id == roomID }?.isPaused == true
    }

    private var role: AgentRole { store.role(id: roleID) ?? RoleCatalog.builtin[0] }
    private var preset: AgentPreset { AgentCatalog.preset(id: presetID) ?? AgentCatalog.defaultPreset }

    private let roomPresets = ["claude", "claude-skip-permissions", "claude-local", "codex", "codex-local", "gemini"]
        .compactMap { AgentCatalog.preset(id: $0) }

    private var isClaude: Bool { preset.executable == "claude" }

    var body: some View {
        Form {
            Section {
                if let rooms = store.rooms[projectPath]?.rooms, rooms.count > 1 {
                    Picker("Комната", selection: $roomID) {
                        ForEach(rooms) { Text($0.name).tag($0.id) }
                    }
                }
                Picker("Роль", selection: $roleID) {
                    ForEach(store.roles) { role in
                        Label(role.title, systemImage: role.icon).tag(role.id)
                    }
                }
                .onChange(of: roleID) { _, _ in fillRoleDefaults() }
                HStack {
                    Text(role.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Управление ролями…") { managingRoles = true }
                        .buttonStyle(.link)
                }
                Picker("Агент", selection: $presetID) {
                    ForEach(roomPresets) { Text($0.title).tag($0.id) }
                }
                if !preset.usesLocalModel, isClaude {
                    Picker("Модель", selection: $model) {
                        Text("По умолчанию").tag("")
                        Text("sonnet").tag("sonnet")
                        Text("opus").tag("opus")
                        Text("haiku").tag("haiku")
                    }
                    .help("Модель Claude Code для этой роли. «По умолчанию» — модель вашего плана.")
                } else if !preset.usesLocalModel {
                    TextField("Model", text: $model, prompt: Text("Default"))
                        .help("Model name passed to \(preset.toolName). Leave empty for its default.")
                }
                TextField("Имя агента", text: $agentName, prompt: Text(role.id))
                    .help("Как агент называется в комнате; по нему лежит его почта .ashterm/inbox/<имя>.md")
                TextField("Первое задание (необязательно)", text: $prompt, axis: .vertical)
                    .lineLimit(2...5)
                Toggle("В отдельном git worktree", isOn: $useWorktree)
                    .help("Новая ветка и папка рядом с репозиторием: агенты не мешают друг другу и вашей работе.")
                if useWorktree {
                    TextField("Ветка", text: $branch)
                    Text("Папка: \(Format.abbreviatePath(projectPath))-\(GitInspector.branchName(branch).replacingOccurrences(of: "/", with: "-"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                AgentPresetOptions(preset: preset)
                if roomIsPaused {
                    Label("Комната на паузе — снимите паузу, чтобы добавить агента.", systemImage: "pause.circle")
                        .foregroundStyle(.orange)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            Section {
                Text("Инструкции роли записываются один раз — при каждом запуске они передаются агенту автоматически, вместе с правилами переписки в комнате.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: presetID) { _, _ in fillModel() }
        .frame(width: 560)
        .navigationTitle("Новый агент · \(URL(fileURLWithPath: projectPath).lastPathComponent)")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Добавить и запустить") { add() }
                    .disabled(roomIsPaused)
                    .help(roomIsPaused ? "Комната на паузе: сначала снимите паузу" : "")
            }
        }
        .sheet(isPresented: $managingRoles, onDismiss: rolesChanged) {
            NavigationStack {
                RolesView()
                    .frame(width: 560, height: 540)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Готово") { managingRoles = false } }
                    }
            }
            .environment(store)
        }
        .onAppear {
            fillRoleDefaults()
        }
    }

    /// A fresh role brings its name and model; a hand-typed name stays.
    private func fillRoleDefaults() {
        if agentName.isEmpty || store.roles.contains(where: { $0.id == agentName }) {
            agentName = role.id
        }
        fillModel()
    }

    /// Roles suggest Claude models, which mean nothing to other agents.
    private func fillModel() {
        model = isClaude ? role.suggestedModel ?? "" : ""
    }

    /// The chosen role may have been edited or deleted.
    private func rolesChanged() {
        if store.role(id: roleID) == nil { roleID = RoleCatalog.builtin[0].id }
        fillRoleDefaults()
    }

    private func add() {
        error = nil
        // The free name first: the instructions and the mailbox must carry the same one.
        let base = RoomStore.sanitize(agentName.trimmingCharacters(in: .whitespaces).isEmpty ? role.id : agentName)
        let name = RoomStore.uniqueName(project: projectPath, base: base)
        do {
            let instructions = try RoleLauncher.prepare(project: projectPath, role: role, agentName: name,
                                                          roomName: store.rooms[projectPath]?.rooms.first { $0.id == roomID }?.name ?? Room.main.name)
            var target = projectPath
            if useWorktree {
                target = try GitInspector.addWorktree(repository: projectPath, branch: branch)
            }
            let command = preset.command(prompt: prompt, model: model, instructions: instructions,
                                         arguments: try RoleLauncher.roomArguments(for: preset))
            let session = store.launch(command: command, in: target)
            _ = try RoomStore.addAgent(project: projectPath, name: name, roleID: role.id, presetID: preset.id,
                                       model: preset.usesLocalModel ? LocalModels.model : (model.isEmpty ? nil : model),
                                       worktree: useWorktree, directory: target,
                                       sessionID: session.id,
                                       task: prompt.trimmingCharacters(in: .whitespaces).isEmpty ? nil : prompt,
                                       roomID: roomID)
            store.changeRoster(projectPath) {}
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// One agent of the room, with its live status and the controls over it.
struct RoomAgentRow: View {
    let agent: RoomAgent
    let projectPath: String
    let onDelete: () -> Void
    @Environment(SessionStore.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: store.role(id: agent.roleID)?.icon ?? "cpu")
                .foregroundStyle(.purple)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(agent.name)
                    if store.rooms[projectPath]?.isLead(agent) == true {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                            .help("Руководитель комнаты: связывается с другими комнатами")
                    }
                    if agent.worktree {
                        Image(systemName: "arrow.triangle.branch")
                            .foregroundStyle(.secondary)
                            .help("Работает в своём git worktree")
                    }
                    RoomStatusBadge(activity: store.activity(of: agent))
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let session = store.session(for: agent), session.billsByAPI, let cost = session.agentCostUSD {
                Text(Format.dollars(cost))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .help("Потрачено агентом по API-ценам")
            }
            Button("Сессия", systemImage: "terminal") { focus() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(store.session(for: agent) == nil)
                .help(store.session(for: agent) == nil ? "Сессия агента закрыта" : "Перейти к сессии агента")
            let pausedAlone = agent.isPaused == true
            let pausedWithRoom = store.rooms[projectPath]?.room(of: agent)?.isPaused == true
            Button(pausedAlone ? "Продолжить" : "Пауза", systemImage: pausedAlone ? "play.fill" : "pause.fill") {
                store.setPaused(!pausedAlone, agent: agent, project: projectPath)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(pausedWithRoom || store.session(for: agent) == nil)
            .help(pausedWithRoom ? "На паузе вся комната" : pausedAlone ? "Продолжить работу" : "Поставить на паузу: процессы замрут, токены не тратятся")
            Button("Назначить руководителем", systemImage: "star") { store.appoint(agent, project: projectPath) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(store.rooms[projectPath]?.isLead(agent) == true)
                .help("Назначить руководителем комнаты")
            Button("Задание", systemImage: "text.badge.plus") {
                store.presentedSheet = .roomTask(projectPath, agent.id)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Новое задание в сессию агента")
            Button("Удалить", systemImage: "trash", action: onDelete)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Убрать из комнаты и завершить его сессию")
        }
    }

    private var detail: String {
        var parts = [store.role(id: agent.roleID)?.title ?? agent.roleID]
        if let model = agent.model, !model.isEmpty { parts.append(model) }
        if let task = agent.task, !task.isEmpty { parts.append("делает: \(task)") }
        return parts.joined(separator: " · ")
    }

    private func focus() {
        guard let session = store.session(for: agent) else { return }
        store.sidebarSelection = session.id
    }
}

/// The dot and the words describing what the agent of a room is doing.
struct RoomStatusBadge: View {
    let activity: RoomActivity

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(color)
            .fontWeight(activity == .needsAttention ? .semibold : .regular)
            .lineLimit(1)
    }

    private var title: String {
        switch activity {
        case .working: "работает"
        case .waitingForTask: "ждёт задания"
        case .needsAttention: "ждёт вас"
        case .paused: "на паузе"
        case .idle: "простой"
        case .closed: "сессия закрыта"
        }
    }

    private var symbol: String {
        switch activity {
        case .working: "circle.dotted.circle"
        case .waitingForTask: "checkmark.circle"
        case .needsAttention: "bell.badge.fill"
        case .paused: "pause.circle.fill"
        case .idle: "pause.circle"
        case .closed: "xmark.circle"
        }
    }

    private var color: Color {
        switch activity {
        case .working: .green
        case .waitingForTask: .purple
        case .needsAttention: .orange
        case .paused: .yellow
        case .idle: .secondary
        case .closed: Color(nsColor: .tertiaryLabelColor)
        }
    }
}

/// A new task for one agent of the room: typed into the agent's session, as if you typed it.
struct RoomTaskSheet: View {
    let projectPath: String
    let agentID: String
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var task = ""

    private var agent: RoomAgent? {
        store.rooms[projectPath]?.agents.first { $0.id == agentID }
    }
    private var session: TerminalSession? {
        agent.flatMap { store.session(for: $0) }
    }
    /// A task can only reach an agent that is still running in its session.
    private var canSend: Bool {
        guard let session else { return false }
        return !session.summary.jobs.isEmpty && !session.isFrozen
    }

    var body: some View {
        Form {
            if let agent {
                LabeledContent("Агент", value: agent.name)
                LabeledContent("Роль", value: store.role(id: agent.roleID)?.title ?? agent.roleID)
                RoomStatusBadge(activity: store.activity(of: agent))
            }
            TextField("Задание", text: $task,
                      prompt: Text("Например: добавь тесты на API /users и почини то, что упало"),
                      axis: .vertical)
                .lineLimit(2...6)
            if let session {
                if session.summary.jobs.isEmpty {
                    Label("Агент в этой сессии уже завершился — текст ушёл бы в shell, а не агенту. Откройте сессию и перезапустите агента.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            } else {
                Label("Сессия агента закрыта — задание некуда отправить.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }
            Text("Задание вводится в сессию агента как обычный ввод: агент получит его в своей сессии.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .navigationTitle("Задание · \(agent?.name ?? "")")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Отправить") { send() }
                    .disabled(!canSend || task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func send() {
        guard canSend, let session else { return }
        session.runCommand(task)
        store.sidebarSelection = session.id
        dismiss()
    }
}