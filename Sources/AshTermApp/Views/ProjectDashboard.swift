import AppKit
import AshCore
import SwiftUI

/// The overview of one project: where it stands, its repository, spending and agents.
struct ProjectDashboard: View {
    let projectPath: String
    @Environment(SessionStore.self) private var store
    @State private var state = ProjectState()
    @State private var git: GitStatus?
    @State private var commits: [GitInspector.Commit] = []
    @State private var month = ProjectSpend()
    @State private var allTime = ProjectSpend()
    @State private var limits: UsageLimits?
    @State private var loaded = false
    @State private var error: String?
    @State private var removing: Removal?
    @State private var naming: RoomName?
    @State private var roomName = ""
    @AppStorage("projectShowsChat") private var showsChat = false

    /// What the confirmation dialog is about to remove.
    private enum Removal {
        case agent(RoomAgent)
        case room(Room)
    }

    /// The room being named: a new one, or an existing one.
    private enum RoomName {
        case new
        case rename(Room)
    }

    private var name: String { URL(fileURLWithPath: projectPath).lastPathComponent }
    private var roster: Roster { store.rooms[projectPath] ?? Roster() }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                header
                Picker("View", selection: $showsChat) {
                    Text("Overview").tag(false)
                    Text("Chat").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if let error = error ?? store.roomError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 10)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
            if showsChat {
                ProjectChatView(projectPath: projectPath)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
            } else {
                overview
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task { await refreshLoop() }
        .confirmationDialog(removalTitle, isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Удалить и завершить сессии", role: .destructive) { confirmRemoval() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Всё, что запущено в сессиях агентов, будет завершено. Файлы проекта и worktree останутся.")
        }
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Название комнаты", text: $roomName)
            Button("Сохранить") { saveRoomName() }
            Button("Отмена", role: .cancel) {}
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Two by two: cards of a row share its height.
                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        statusCard
                        gitCard
                    }
                    GridRow {
                        budgetCard
                        limitsCard
                    }
                }
                ForEach(roster.rooms) { roomCard($0) }
                sessionsCard
            }
            .padding([.horizontal, .bottom], 20)
            .padding(.top, 4)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.largeTitle.weight(.semibold))
                Text(Format.abbreviatePath(projectPath))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            if !roster.agents.isEmpty {
                let allPaused = roster.rooms.allSatisfy { $0.isPaused == true }
                Button(allPaused ? "Продолжить всё" : "Пауза всем", systemImage: allPaused ? "play.fill" : "pause.fill") {
                    store.setPaused(!allPaused, project: projectPath)
                }
            }
            Button("Новая комната", systemImage: "plus.rectangle.on.rectangle") {
                roomName = ""
                naming = .new
            }
            Menu {
                if let resume = AgentCatalog.preset(id: "claude-continue") {
                    Button("Продолжить последний разговор") { store.quickLaunch(resume, in: projectPath) }
                }
                AgentPresetMenuItems { store.quickLaunch($0, in: projectPath) }
                Divider()
                Button("Открыть сессию в папке") { store.newSession(in: projectPath) }
                Button("Показать в Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: projectPath)])
                }
            } label: {
                Label("Claude Code", systemImage: "sparkles")
            } primaryAction: {
                store.quickLaunch(AgentCatalog.defaultPreset, in: projectPath)
            }
            .fixedSize()
        }
    }

    // MARK: Cards

    private var statusCard: some View {
        DashboardCard(title: "Стадия", icon: "flag") {
            Picker("Стадия", selection: stageBinding) {
                Text("Не выбрана").tag(ProjectStage?.none)
                ForEach(ProjectStage.allCases) { Text($0.title).tag(Optional($0)) }
            }
            .labelsHidden()
            .fixedSize()
            HStack(spacing: 4) {
                let position = state.stage.flatMap { ProjectStage.allCases.firstIndex(of: $0) } ?? -1
                ForEach(Array(ProjectStage.allCases.enumerated()), id: \.element) { index, stage in
                    Capsule()
                        .fill(index <= position ? Color.purple : Color.secondary.opacity(0.2))
                        .frame(height: 5)
                        .help(stage.title)
                }
            }
            if let note = state.note {
                Text(note.text).textSelection(.enabled)
                Text("\(note.author) · \(Format.relative(note.date))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Агенты пока не оставляли статус.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var gitCard: some View {
        DashboardCard(title: "Git", icon: "arrow.triangle.branch") {
            if let git {
                HStack(spacing: 8) {
                    Text(git.branch ?? "detached").font(.headline).lineLimit(1)
                    if git.ahead > 0 { Text("↑\(git.ahead)") }
                    if git.behind > 0 { Text("↓\(git.behind)") }
                }
                Text(changes(git))
                    .font(.callout)
                    .foregroundStyle(git.isDirty ? Color.orange : Color.secondary)
                ForEach(commits) { commit in
                    HStack(spacing: 6) {
                        Text(commit.subject).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Format.relative(commit.date))
                            .foregroundStyle(.secondary)
                            .layoutPriority(1)
                    }
                    .font(.caption)
                    .help(commit.id)
                }
            } else {
                Text(loaded ? "Не git-репозиторий" : "Читаю репозиторий…").foregroundStyle(.secondary)
            }
        }
    }

    private var budgetCard: some View {
        DashboardCard(title: "Бюджет и расход", icon: "dollarsign.circle") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.dollars(month.totalUSD)).font(.title2.weight(.semibold)).monospacedDigit()
                Text("за этот месяц").foregroundStyle(.secondary)
            }
            if let budget = state.monthlyBudgetUSD, budget > 0 {
                ProgressView(value: min(month.totalUSD / budget, 1))
                    .tint(month.totalUSD >= budget ? .red : month.totalUSD >= budget * 0.8 ? .orange : .green)
                if month.totalUSD >= budget {
                    Label("Бюджет превышен", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            if month.subscriptionUSD > 0 {
                Text(month.apiUSD > 0
                     ? "Из них по API \(Format.dollars(month.apiUSD)); остальное — по подписке, это оценка по API-ценам."
                     : "Всё по подписке: это оценка по API-ценам, а не счёт.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("Бюджет на месяц, $")
                TextField("Бюджет на месяц, $", value: budgetBinding, format: .number.precision(.fractionLength(0...2)),
                          prompt: Text("без бюджета"))
                    .labelsHidden()
                    .frame(maxWidth: 110)
            }
            Text("Всего за время проекта: \(Format.dollars(allTime.totalUSD)) · \(Format.tokens(allTime.tokens)) токенов")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var limitsCard: some View {
        DashboardCard(title: "Лимиты подписки", icon: "gauge.with.needle") {
            if let limits {
                if let window = limits.fiveHour { limitRow("5 часов", window) }
                if let window = limits.sevenDay { limitRow("7 дней", window) }
                Text("Общие на аккаунт. Обновлено \(Format.relative(limits.updatedAt)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Появятся после первого ответа Claude Code, запущенного из ashTerm по подписке Pro или Max.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func limitRow(_ title: String, _ window: UsageLimits.Window) -> some View {
        // Once the window has reset, the last reported share says nothing.
        let expired = window.resetsAt.map { $0 < Date() } ?? false
        let used = expired ? 0 : min(window.usedPercent, 100)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(expired ? "окно обновилось" : "\(Int(used.rounded()))%").monospacedDigit()
            }
            ProgressView(value: used / 100)
                .tint(used >= 90 ? .red : used >= 70 ? .orange : .green)
            if let resets = window.resetsAt, !expired {
                Text("Сброс \(Format.relative(resets))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func roomCard(_ room: Room) -> some View {
        let agents = roster.agents(in: room.id)
        let working = agents.filter { store.activity(of: $0) == .working }.count
        let paused = room.isPaused == true
        let title = paused ? "\(room.name) · на паузе" : room.isElecting == true ? "\(room.name) · выбирают руководителя" : working > 0 ? "\(room.name) · работают: \(working)" : room.name
        return DashboardCard(title: title, icon: "person.2") {
            if agents.isEmpty {
                Text("В комнате пока никого.").foregroundStyle(.secondary)
            }
            ForEach(agents) { agent in
                RoomAgentRow(agent: agent, projectPath: projectPath) { removing = .agent(agent) }
                if agent.id != agents.last?.id { Divider() }
            }
            HStack {
                Button("Добавить агента…", systemImage: "plus") {
                    store.presentedSheet = .addAgent(projectPath, room: room.id)
                }
                if agents.count > 1 {
                    Button("Выбрать руководителя") { store.startElection(in: room.id, project: projectPath) }
                        .help("Агенты комнаты проголосуют; это расходует немного токенов")
                }
                if !agents.isEmpty || paused {
                    Button(paused ? "Продолжить" : "Пауза комнаты", systemImage: paused ? "play.fill" : "pause.fill") {
                        store.setPaused(!paused, room: room, project: projectPath)
                    }
                }
                Spacer()
                Button("Переименовать", systemImage: "pencil") {
                    roomName = room.name
                    naming = .rename(room)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Переименовать комнату")
                if roster.rooms.count > 1 {
                    Button("Удалить комнату", systemImage: "trash") { removing = .room(room) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Удалить комнату вместе с агентами")
                }
            }
        }
    }

    private var removalTitle: String {
        switch removing {
        case .agent(let agent): "Удалить агента «\(agent.name)»?"
        case .room(let room): "Удалить комнату «\(room.name)» и всех её агентов?"
        case nil: ""
        }
    }

    private var namingTitle: String {
        if case .rename = naming { return "Переименовать комнату" }
        return "Новая комната"
    }

    private func confirmRemoval() {
        switch removing {
        case .agent(let agent): store.removeAgent(agent, project: projectPath)
        case .room(let room): store.removeRoom(room, project: projectPath)
        case nil: break
        }
        removing = nil
    }

    private func saveRoomName() {
        let value = roomName.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        let renamed: Room? = if case .rename(let room) = naming { room } else { nil }
        store.changeRoster(projectPath) {
            if let renamed {
                try RoomStore.renameRoom(project: projectPath, id: renamed.id, name: value)
            } else {
                try RoomStore.addRoom(project: projectPath, name: value)
            }
        }
    }

    @ViewBuilder
    private var sessionsCard: some View {
        let sessions = store.sessions.filter {
            let directory = $0.summary.workingDirectory ?? $0.workingDirectory
            return directory == projectPath || directory.hasPrefix(projectPath + "/")
        }
        if !sessions.isEmpty {
            DashboardCard(title: "Открытые сессии", icon: "terminal") {
                ForEach(sessions) { session in
                    Button {
                        store.sidebarSelection = session.id
                    } label: {
                        HStack {
                            let label = store.label(for: session)
                            Text(label.title)
                            Text(label.detail ?? session.summary.activity ?? "").foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func changes(_ git: GitStatus) -> String {
        guard git.isDirty else { return "Изменений нет" }
        var parts: [String] = []
        if git.staged > 0 { parts.append("в индексе \(git.staged)") }
        if git.modified > 0 { parts.append("изменено \(git.modified)") }
        if git.untracked > 0 { parts.append("новых \(git.untracked)") }
        if git.conflicted > 0 { parts.append("конфликтов \(git.conflicted)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Data

    private var stageBinding: Binding<ProjectStage?> {
        Binding(get: { state.stage }, set: { value in update { $0.stage = value } })
    }

    private var budgetBinding: Binding<Double?> {
        Binding(get: { state.monthlyBudgetUSD },
                set: { value in update { $0.monthlyBudgetUSD = (value ?? 0) > 0 ? value : nil } })
    }

    /// Reads the file again first, so a status an agent has just written is not lost.
    private func update(_ change: (inout ProjectState) -> Void) {
        var fresh = ProjectState.load(project: projectPath)
        change(&fresh)
        do {
            try fresh.save(project: projectPath)
            state = fresh
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func refreshLoop() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func refresh() async {
        let path = projectPath
        let repository = await Task.detached(priority: .utility) {
            (status: GitInspector.status(at: path), commits: GitInspector.recentCommits(at: path, limit: 4),
             state: ProjectState.load(project: path))
        }.value
        let records = await store.agentUsage()
        let directories = [path] + roster.agents.map(\.directory)
        let monthStart = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
        git = repository.status
        commits = repository.commits
        state = repository.state
        month = ProjectSpend.of(records, directories: directories, since: monthStart)
        allTime = ProjectSpend.of(records, directories: directories)
        limits = UsageLimits.load()
        loaded = true
    }
}

/// A titled block of the dashboard.
struct DashboardCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }
}
