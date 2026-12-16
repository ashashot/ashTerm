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
    @AppStorage("projectTab") private var tab = ProjectTab.overview

    /// The views of a project, switched by the control under the header.
    private enum ProjectTab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case tasks = "Tasks"
        case chat = "Chat"
        case memory = "Memory"
        var id: String { rawValue }
    }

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
                Picker("View", selection: $tab) {
                    ForEach(ProjectTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if let error = error ?? store.roomError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
                if let notice = store.relaunchNotice {
                    Label(notice, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 10)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
            switch tab {
            case .memory:
                ProjectMemoryView(project: projectPath)
                    .id(projectPath)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
            case .chat:
                ProjectChatView(projectPath: projectPath)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
            case .tasks:
                ProjectTasksView(projectPath: projectPath)
                    .id(projectPath)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
            case .overview:
                overview
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task { await refreshLoop() }
        .confirmationDialog(removalTitle, isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Delete and End Sessions", role: .destructive) { confirmRemoval() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everything running in the agents' sessions will be terminated. Project files and worktrees stay.")
        }
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Room name", text: $roomName)
            Button("Save") { saveRoomName() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                approvalsCard
                ProjectResources(project: projectPath, roster: roster).id(projectPath)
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
            let closed = store.closedAgents(projectPath)
            if !closed.isEmpty {
                Button("Launch all agents", systemImage: "play.circle") {
                    store.relaunchAll(in: projectPath)
                }
                .help("Start every closed agent of the project, each on its own role and model")
            }
            if !roster.agents.isEmpty {
                let allPaused = roster.rooms.allSatisfy { $0.isPaused == true }
                Button(allPaused ? "Resume All" : "Pause All", systemImage: allPaused ? "play.fill" : "pause.fill") {
                    store.setPaused(!allPaused, project: projectPath)
                }
            }
            Button("New Room", systemImage: "plus.rectangle.on.rectangle") {
                roomName = ""
                naming = .new
            }
            Menu {
                if let resume = AgentCatalog.preset(id: "claude-continue") {
                    Button("Continue Last Conversation") { store.quickLaunch(resume, in: projectPath) }
                }
                AgentPresetMenuItems { store.quickLaunch($0, in: projectPath) }
                Divider()
                Button("Open a Session in the Folder") { store.newSession(in: projectPath) }
                Button("Show in Finder") {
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

    /// Agents of every room of the project that wait for the user's answer, oldest first.
    @ViewBuilder
    private var approvalsCard: some View {
        let waiting = store.approvals(in: projectPath)
        if !waiting.isEmpty {
            DashboardCard(title: "Waiting for you · \(waiting.count)", icon: "bell.badge") {
                ForEach(waiting) { approval in
                    ApprovalRow(approval: approval)
                    if approval.id != waiting.last?.id { Divider() }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(DesignTokens.Status.attention.opacity(0.5)))
        }
    }

    private var statusCard: some View {
        DashboardCard(title: "Stage", icon: "flag") {
            Picker("Stage", selection: stageBinding) {
                Text("Not chosen").tag(ProjectStage?.none)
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
                Text("Agents have not left a status yet.")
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
                Text(loaded ? "Not a git repository" : "Reading the repository…").foregroundStyle(.secondary)
            }
        }
    }

    private var budgetCard: some View {
        DashboardCard(title: "Budget and Spending", icon: "dollarsign.circle") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.dollars(month.totalUSD)).font(.title2.weight(.semibold)).monospacedDigit()
                Text("this month").foregroundStyle(.secondary)
            }
            if let budget = state.monthlyBudgetUSD, budget > 0 {
                ProgressView(value: min(month.totalUSD / budget, 1))
                    .tint(month.totalUSD >= budget ? .red : month.totalUSD >= budget * 0.8 ? .orange : .green)
                if month.totalUSD >= budget {
                    Label("Budget exceeded", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            if month.subscriptionUSD > 0 {
                Text(month.apiUSD > 0
                     ? "\(Format.dollars(month.apiUSD)) of it via API; the rest is on subscription, estimated at API prices."
                     : "All on subscription: an estimate at API prices, not a bill.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("Monthly budget, $")
                TextField("Monthly budget, $", value: budgetBinding, format: .number.precision(.fractionLength(0...2)),
                          prompt: Text("no budget"))
                    .labelsHidden()
                    .frame(maxWidth: 110)
            }
            Text("Over the whole project: \(Format.dollars(allTime.totalUSD)) · \(Format.tokens(allTime.tokens)) tokens")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var limitsCard: some View {
        DashboardCard(title: "Subscription Limits", icon: "gauge.with.needle") {
            if let limits {
                if let window = limits.fiveHour { limitRow("5 hours", window) }
                if let window = limits.sevenDay { limitRow("7 days", window) }
                Text("Shared by the account. Updated \(Format.relative(limits.updatedAt)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Appear after the first answer of a Claude Code launched from ashTerm on a Pro or Max subscription.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Divider()
            Toggle("Fall back to a local model", isOn: fallbackBinding)
                .help("When an agent's paid limits run out, restart it on the local model from Settings → Agents, resuming its conversation")
            ForEach(store.fallenBack(projectPath)) { agent in
                HStack(spacing: 6) {
                    Image(systemName: "desktopcomputer").foregroundStyle(DesignTokens.Status.attention)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(store.role(id: agent.roleID)?.title ?? agent.name) on \(agent.model ?? "a local model")")
                            .lineLimit(1)
                        if let origin = agent.fallback {
                            Text("\(origin.reason) · \(Format.relative(origin.date))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Button("Switch Back") { store.switchBack(agent, project: projectPath) }
                        .controlSize(.small)
                        .help("Restart the agent on \(agent.fallback?.model ?? agent.fallback?.presetID ?? "its own model")")
                }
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
                Text(expired ? "window has reset" : "\(Int(used.rounded()))%").monospacedDigit()
            }
            ProgressView(value: used / 100)
                .tint(used >= 90 ? .red : used >= 70 ? .orange : .green)
            if let resets = window.resetsAt, !expired {
                Text("Resets \(Format.relative(resets))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func roomCard(_ room: Room) -> some View {
        let agents = roster.agents(in: room.id)
        let working = agents.filter { store.activity(of: $0) == .working }.count
        let paused = room.isPaused == true
        let title = paused ? "\(room.name) · paused" : room.isElecting == true ? "\(room.name) · electing a lead" : working > 0 ? "\(room.name) · working: \(working)" : room.name
        return DashboardCard(title: title, icon: "person.2") {
            if agents.isEmpty {
                Text("Nobody in the room yet.").foregroundStyle(.secondary)
            }
            ForEach(agents) { agent in
                RoomAgentRow(agent: agent, projectPath: projectPath) { removing = .agent(agent) }
                if agent.id != agents.last?.id { Divider() }
            }
            HStack {
                let closed = store.closedAgents(projectPath, room: room)
                if !closed.isEmpty {
                    Button("Launch all agents", systemImage: "play.circle") {
                        store.relaunchAll(in: projectPath, room: room)
                    }
                    .help("Start every closed agent of the room, each on its own role and model")
                }
                Button("Add Agent…", systemImage: "plus") {
                    store.presentedSheet = .addAgent(projectPath, room: room.id)
                }
                if agents.count > 1 {
                    Button("Elect a Lead") { store.startElection(in: room.id, project: projectPath) }
                        .help("The agents of the room will vote; this spends a few tokens")
                }
                if !agents.isEmpty || paused {
                    Button(paused ? "Resume" : "Pause Room", systemImage: paused ? "play.fill" : "pause.fill") {
                        store.setPaused(!paused, room: room, project: projectPath)
                    }
                }
                Spacer()
                Button("Rename", systemImage: "pencil") {
                    roomName = room.name
                    naming = .rename(room)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Rename the room")
                if roster.rooms.count > 1 {
                    Button("Delete Room", systemImage: "trash") { removing = .room(room) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Delete the room with its agents")
                }
            }
        }
    }

    private var removalTitle: String {
        switch removing {
        case .agent(let agent): "Delete the agent “\(agent.name)”?"
        case .room(let room): "Delete the room “\(room.name)” and all its agents?"
        case nil: ""
        }
    }

    private var namingTitle: String {
        if case .rename = naming { return "Rename Room" }
        return "New Room"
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

    private func changes(_ git: GitStatus) -> String {
        guard git.isDirty else { return "No changes" }
        var parts: [String] = []
        if git.staged > 0 { parts.append("staged \(git.staged)") }
        if git.modified > 0 { parts.append("modified \(git.modified)") }
        if git.untracked > 0 { parts.append("new \(git.untracked)") }
        if git.conflicted > 0 { parts.append("conflicts \(git.conflicted)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Data

    private var stageBinding: Binding<ProjectStage?> {
        Binding(get: { state.stage }, set: { value in update { $0.stage = value } })
    }

    private var fallbackBinding: Binding<Bool> {
        Binding(get: { state.fallsBackToLocalModel }, set: { value in update { $0.fallsBackToLocalModel = value } })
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

// MARK: Project resources

/// A room session belongs to its project even if the shell has changed directory.
/// For a standalone terminal, use the longest matching project or worktree root.
enum ProjectSessionScope {
    static func owner(directory: String, assigned: String?, roots: [String: String]) -> String? {
        if let assigned { return assigned }
        var candidate = directory
        while !candidate.isEmpty {
            if let project = roots[candidate] { return project }
            guard let slash = candidate.lastIndex(of: "/") else { break }
            candidate.removeSubrange(slash...)
        }
        return roots["/"]
    }
}

private struct ProjectResources: View {
    let project: String
    let roster: Roster
    @Environment(SessionStore.self) private var store
    @State private var showAll = false

    private var sessions: [TerminalSession] {
        var roots = Dictionary(store.projects.flatMap(\.projectTree).map { ($0.path, $0.path) },
                               uniquingKeysWith: { first, _ in first })
        roots[project] = project
        for (path, room) in store.rooms {
            for agent in room.agents where agent.worktree { roots[agent.directory] = path }
        }
        return store.sessions.filter { session in
            guard session.isRunning else { return false }
            let directory = session.summary.workingDirectory ?? session.workingDirectory
            return ProjectSessionScope.owner(directory: directory, assigned: store.roomAgent(of: session)?.project,
                                             roots: roots) == project
        }
    }

    var body: some View {
        let live = sessions
        let summaries = live.map(\.summary)
        let rows = summaries.flatMap(\.rows)
        let ports = Set(summaries.flatMap(\.ports)).sorted()
        let agents = summaries.flatMap(\.agents)
        let models = Set(agents.compactMap { $0.agent?.model }).sorted()
        let apps = InspectorDigest.topGroups(rows.map(InspectorDigest.Item.init))
        let paths = [project] + roster.agents.filter(\.worktree).map(\.directory)
        DashboardCard(title: "Project Resources", icon: "cpu") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), alignment: .leading)], alignment: .leading, spacing: 10) {
                ResourceMetric(title: "Sessions", value: String(live.count))
                ResourceMetric(title: "Agent processes", value: String(agents.count))
                ResourceMetric(title: "Processes", value: String(rows.count))
                ResourceMetric(title: "CPU", value: String(format: "%.1f%%", summaries.reduce(0) { $0 + $1.cpuPercent }))
                    .help("100% is one fully used CPU core.")
                ResourceMetric(title: "Memory", value: Format.bytes(summaries.reduce(0) { $0 + $1.footprintBytes }))
                    .help("Combined memory footprint reported by macOS.")
            }
            if !agents.isEmpty {
                LabeledContent("Reported models", value: models.isEmpty ? "Not reported" : models.joined(separator: ", "))
            }
            if !ports.isEmpty {
                let list = ports.map { ":\($0)" }.joined(separator: "  ")
                LabeledContent("Listening ports (\(ports.count))") {
                    Text(list).lineLimit(1).help(list).textSelection(.enabled)
                }
            }
            ProjectDiskRow(paths: paths).id(paths)
            if !apps.isEmpty {
                Divider()
                Text("Top apps by CPU and memory").font(.subheadline.weight(.medium))
                ForEach(apps, id: \.name) { app in
                    LabeledContent("\(app.name) × \(app.count)") {
                        Text(String(format: "%.1f%% CPU", app.cpu) + " · " + Format.bytes(app.bytes)).monospacedDigit()
                    }
                }
            }
            if !live.isEmpty {
                Divider()
                Text("Open sessions").font(.subheadline.weight(.medium))
                ForEach(live.prefix(showAll ? live.count : 4)) { session in
                    ProjectSessionLink(session: session)
                }
                if live.count > 4 {
                    Button(showAll ? "Show less" : "Show all \(live.count) sessions") { showAll.toggle() }
                        .buttonStyle(.link)
                }
            }
            Text("Live usage covers running ashTerm sessions only. Open a session for its processes and port owners.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ResourceMetric: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
        }
    }
}

private struct ProjectSessionLink: View {
    let session: TerminalSession
    @Environment(SessionStore.self) private var store

    var body: some View {
        let summary = session.summary
        let label = store.label(for: session)
        let configured = store.roomAgent(of: session)?.agent.model
        Button {
            store.focus(session)
            store.isInspectorPresented = true
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label.title).lineLimit(1)
                    if let detail = label.detail ?? summary.activity {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let configured, !summary.agents.isEmpty, summary.agentInfos.allSatisfy({ $0.model == nil }) {
                        Text("Configured model: \(configured)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(String(format: "%.1f%% CPU", summary.cpuPercent) + " · " + Format.bytes(summary.footprintBytes))
                    .monospacedDigit()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ProjectDiskRow: View {
    let paths: [String]
    @State private var scanning = false
    @State private var usage: ProjectDiskUsage?
    @State private var error: String?

    var body: some View {
        LabeledContent("Disk usage") {
            if scanning {
                ProgressView().controlSize(.small)
                Button("Cancel") { scanning = false }
            } else {
                if let usage {
                    Text(Format.bytes(usage.bytes))
                    if usage.partial { Text("Partial result").foregroundStyle(.orange) }
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button(usage == nil ? "Calculate" : "Recalculate") { scanning = true }
            }
        }
        .help("Allocated file space in the project and agent worktrees, excluding ashTerm metadata. Shared APFS blocks can be counted more than once.")
        .task(id: scanning) {
            guard scanning else { return }
            let roots = paths
            let task = Task.detached(priority: .utility) { try ProjectDiskUsage.measure(paths: roots) }
            do {
                let result = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: { task.cancel() }
                try Task.checkCancellation()
                usage = result
                error = nil
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
            scanning = false
        }
    }
}

/// One agent waiting for the user: who, where, since when and what it asks.
private struct ApprovalRow: View {
    let approval: PendingApproval
    @Environment(SessionStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: approval.icon ?? "bell.badge.fill")
                .foregroundStyle(DesignTokens.Status.attention)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(approval.title).fontWeight(.semibold).lineLimit(1)
                    if let room = approval.room {
                        Text(room).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text("· waiting \(Text(approval.since, style: .relative))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .font(.callout)
                Text(approval.question ?? "Needs your attention")
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if approval.keys != nil {
                Button("Approve", systemImage: "checkmark") { store.answer(approval, approve: true) }
                    .tint(DesignTokens.Status.working)
                    .buttonStyle(.borderedProminent)
                    .help("Allow once: the agent's first choice")
                Button("Reject", systemImage: "xmark") { store.answer(approval, approve: false) }
                    .help("Decline: the agent backs out and waits for your words")
            }
            Button("Open", systemImage: "arrow.up.forward.square") { store.sidebarSelection = approval.sessionID }
                .help(approval.keys == nil ? "No menu to answer here: open the session to reply" : "Open the session")
        }
        .controlSize(.small)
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


// MARK: - Tasks

private extension ProjectTask.Status {
    var icon: String {
        switch self {
        case .todo: "circle"
        case .inProgress: "arrow.triangle.2.circlepath"
        case .blocked: "exclamationmark.octagon"
        case .done: "checkmark.circle.fill"
        }
    }
}

private struct ProjectAutomation: View {
    @AppStorage private var assign: Bool
    @AppStorage private var review: Bool
    @AppStorage private var pause: Bool
    @AppStorage private var recover: Bool

    init(project: String) {
        _assign = AppStorage(wrappedValue: false, "autoAssign:" + project)
        _review = AppStorage(wrappedValue: false, "autoReview:" + project)
        _recover = AppStorage(wrappedValue: false, "recoverWork:" + project)
        _pause = AppStorage(wrappedValue: false, "pauseOnBudget:" + project)
    }

    var body: some View {
        Menu("Automation", systemImage: "gearshape") {
            Toggle("Auto-assign new tasks", isOn: $assign)
            Toggle("Request review on completion", isOn: $review)
            Toggle("Pause agents at budget limits", isOn: $pause)
            Toggle("Resume in-progress work at launch", isOn: $recover)
        }
        .fixedSize()
        .help("Applies to this project. A task budget pauses its assignee. The monthly budget pauses all project agents.")
    }
}

/// The project's task list: create, edit and set the status of tasks.
private struct ProjectTasksView: View {
    let projectPath: String
    @Environment(SessionStore.self) private var store
    @State private var tasks: [ProjectTask] = []
    @State private var loadError: String?
    @State private var editing: TaskDraft?
    @State private var isolatedTask: ProjectTask?

    private var roster: Roster { store.rooms[projectPath] ?? Roster() }

    /// Open tasks first, unassigned ones above the assigned, finished ones last; newest first.
    private var sorted: [ProjectTask] {
        tasks.sorted { a, b in
            let keyA = (a.status == .done ? 2 : 0) + (a.agentID == nil ? 0 : 1)
            let keyB = (b.status == .done ? 2 : 0) + (b.agentID == nil ? 0 : 1)
            return keyA == keyB ? a.updatedAt > b.updatedAt : keyA < keyB
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(tasks.count) \(tasks.count == 1 ? "task" : "tasks")")
                    .foregroundStyle(.secondary)
                Spacer()
                ProjectAutomation(project: projectPath).id(projectPath)
                VoiceTaskButton(project: projectPath, roster: roster) { task in
                    editing = TaskDraft(task: task, creating: true)
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                Button("Copy Brief", systemImage: "doc.on.doc") {
                    let brief = ProjectHandoff.brief(name: URL(fileURLWithPath: projectPath).lastPathComponent,
                                                     status: ProjectState.load(project: projectPath).note?.text,
                                                     tasks: tasks, roster: roster)
                    NSPasteboard.general.clearContents()
                    if !NSPasteboard.general.setString([brief, ProjectMemory.context(project: projectPath)].filter { !$0.isEmpty }.joined(separator: "\n\n"), forType: .string) {
                        loadError = "Could not copy the project brief."
                    }
                }
                .disabled(loadError != nil)
                .help("Copy the latest status and up to five tasks per status, including owners and task IDs.")
                Button("New Task", systemImage: "plus") {
                    editing = TaskDraft(task: ProjectTask(title: ""), creating: true)
                }
            }
            if let loadError {
                HStack {
                    Label(loadError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    Button("Retry") { reload() }
                }
            }
            if tasks.isEmpty && loadError == nil {
                ContentUnavailableView("No tasks yet", systemImage: "checklist",
                                       description: Text("Create a task and optionally assign it to a room or an agent."))
                    .frame(maxHeight: .infinity)
            } else {
                List(sorted) { task in
                    Button { editing = TaskDraft(task: task, creating: false) } label: {
                        TaskRow(task: task, roster: roster, project: projectPath)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if ProjectHandoff.worktreeBranch(for: task) != nil {
                            Button("Assign to New Worktree Agent…", systemImage: "arrow.triangle.branch") {
                                isolatedTask = task
                            }
                            Divider()
                        }
                        if task.status == .inProgress, let agent = roster.agents.first(where: { $0.id == task.agentID }),
                           store.session(for: agent) == nil {
                            Button("Resume Assigned Agent", systemImage: "play") {
                                store.relaunch(agent, project: projectPath, resume: true)
                            }
                            .disabled(roster.isPaused(agent))
                        }
                        if task.status == .done {
                            Button("Request Changes…", systemImage: "arrow.uturn.backward") {
                                editing = TaskDraft(task: task, creating: false, requestingChanges: true)
                            }
                            let reviewers = ProjectHandoff.reviewers(for: task, roster: roster)
                            Menu("Request Review") {
                                ForEach(reviewers) { reviewer in
                                    Button(reviewer.name) {
                                        let review = ProjectHandoff.review(task, by: reviewer, roster: roster)
                                        editing = TaskDraft(task: review, creating: true)
                                    }
                                }
                            }
                            .disabled(reviewers.isEmpty)
                            Divider()
                        }
                        ForEach(ProjectTask.Status.allCases, id: \.self) { status in
                            Button(status.label, systemImage: status.icon) { setStatus(status, of: task) }
                                .disabled(status == task.status)
                        }
                    }
                }
            }
        }
        .padding([.horizontal, .bottom], 20)
        .task(id: store.taskRevision) { reload() }
        .sheet(item: $isolatedTask) { task in
            NavigationStack {
                AddAgentSheet(projectPath: projectPath, roomID: task.roomID ?? roster.rooms.first?.id ?? Room.mainID,
                              linkedTask: task)
            }
        }
        .sheet(item: $editing) { draft in
            TaskEditor(draft: draft, projectPath: projectPath, roster: roster) { reload() }
        }
    }

    private func reload() {
        do {
            tasks = try store.projectTasks(projectPath)
            loadError = nil
        } catch {
            loadError = "Could not load tasks: \(error.localizedDescription)"
        }
    }

    private func setStatus(_ status: ProjectTask.Status, of task: ProjectTask) {
        var changed = task
        changed.status = status
        do {
            guard try store.projectTasks(projectPath).first(where: { $0.id == task.id }) == task else {
                reload()
                loadError = "This task was changed elsewhere; the list is refreshed."
                return
            }
            try store.saveProjectTask(changed, project: projectPath, creating: false)
            reload()
        } catch {
            loadError = "Could not change the status: \(error.localizedDescription)"
        }
    }
}

enum ProjectHandoff {
    static func worktreeBranch(for task: ProjectTask) -> String? {
        guard task.status == .todo, task.id.count == 8,
              task.id.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return "task/" + task.id
    }

    static func reviewers(for task: ProjectTask, roster: Roster) -> [RoomAgent] {
        guard task.status == .done, !task.description.hasPrefix("Review of task ") else { return [] }
        let author = roster.agents.first { $0.id == task.agentID }
        let room = task.roomID ?? author.map { roster.roomID(of: $0) }
        return roster.agents.filter { agent in
            agent.id != task.agentID && !roster.isPaused(agent) &&
                (room == nil || roster.roomID(of: agent) == room)
        }
    }

    static func review(_ task: ProjectTask, by reviewer: RoomAgent, roster: Roster) -> ProjectTask {
        let author = roster.agents.first { $0.id == task.agentID }
        var lines = ["Review of task \(task.id). \(task.title)"]
        if let author, author.worktree { lines.append("Author’s worktree: \(author.directory)") }
        lines.append("Check the changes against the requirements and run relevant tests. Report findings with file locations, test results and any remaining risks. Leave the code unchanged.")
        if !task.requirements.isEmpty { lines.append("Requirements:\n" + task.requirements) }
        if let result = task.result { lines.append("Result:\n" + result) }
        return ProjectTask(title: String("Review · \(task.title)".prefix(ProjectTaskStore.maxTitleLength)),
                           description: String(lines.joined(separator: "\n\n").prefix(ProjectTaskStore.maxDescriptionLength)),
                           roomID: roster.roomID(of: reviewer), agentID: reviewer.id)
    }

    static func brief(name: String, status: String?, tasks: [ProjectTask], roster: Roster) -> String {
        var lines = [name]
        if let status, !status.isEmpty { lines.append(String(status.prefix(500))) }
        for state in [ProjectTask.Status.blocked, .inProgress, .todo, .done] {
            let matches = tasks.filter { $0.status == state }.sorted { $0.updatedAt > $1.updatedAt }
            guard !matches.isEmpty else { continue }
            lines.append("\n\(state.label) (\(matches.count))")
            for task in matches.prefix(5) {
                let owner = roster.agents.first { $0.id == task.agentID }?.name ?? "Unassigned"
                let title = task.title.split(whereSeparator: \.isNewline).joined(separator: " ")
                lines.append("- \(task.id) · \(owner) · \(title.prefix(120))")
            }
            if matches.count > 5 { lines.append("+ \(matches.count - 5) more") }
        }
        return lines.joined(separator: "\n")
    }
}

private struct TaskDraft: Identifiable {
    let id = UUID()
    var task: ProjectTask
    let creating: Bool
    var requestingChanges = false
}

private struct TaskRow: View {
    let task: ProjectTask
    let roster: Roster

    let project: String

    private var assignee: String {
        let room = task.roomID.flatMap { id in roster.rooms.first { $0.id == id }?.name }
        let agent = task.agentID.flatMap { id in roster.agents.first { $0.id == id }?.name }
        if let agent { return [room, agent].compactMap { $0 }.joined(separator: " / ") }
        let recipient = ProjectTaskStore.recipient(for: task, roster: roster)?.name
        let who = recipient.map { "Unassigned → \($0)" } ?? "Unassigned"
        return [room, who].compactMap { $0 }.joined(separator: " / ")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: task.status.icon)
                .foregroundStyle(task.status == .done ? .green : .secondary)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).font(.body.weight(.medium))
                TaskSpendLabel(project: project, id: task.id)
                if !task.description.isEmpty {
                    Text(task.description).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                if let result = task.result {
                    Text("Result: \(result)").font(.callout).lineLimit(2)
                }
            }
            Spacer()
            Text(assignee).font(.callout).foregroundStyle(.secondary)
            Text(task.status.label)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(task.title), \(task.status.label), \(assignee)")
    }
}

private struct TaskSpendLabel: View {
    @AppStorage private var amount: Double?
    @AppStorage private var limit: Double

    init(project: String, id: String) {
        _amount = AppStorage(TaskMeter.costKey(project, id))
        _limit = AppStorage(wrappedValue: 0, TaskMeter.budgetKey(project, id))
    }

    var body: some View {
        let value = amount.map { "≈ " + Format.dollars($0) } ?? "No usage reported"
        let budget = limit > 0 ? " / " + Format.dollars(limit) : ""
        Text(value + budget)
            .font(.caption.monospacedDigit())
            .foregroundStyle(TaskMeter.reached(amount ?? 0, limit: limit) ? Color.red : Color.secondary)
            .help("Observed changes at API rates while In Progress. Concurrent tasks share usage equally.")
    }
}

private extension ProjectTask {
    var resultText: String {
        get { result ?? "" }
        set { result = newValue.isEmpty ? nil : newValue }
    }
}

private struct TaskEditor: View {
    let projectPath: String
    let roster: Roster
    let creating: Bool
    let onSaved: () -> Void
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The task as it was when the editor opened, or as last reloaded from disk.
    @State private var budget: Double?
    @State private var requestingChanges: Bool
    @State private var changes = ""
    @State private var base: ProjectTask
    @State private var task: ProjectTask
    @State private var error: String?
    /// The stored task, when it differs from `base`: changed elsewhere (the CLI) meanwhile.
    @State private var conflict: ProjectTask?
    @State private var hint: String?
    @FocusState private var titleFocused: Bool

    init(draft: TaskDraft, projectPath: String, roster: Roster, onSaved: @escaping () -> Void) {
        self.projectPath = projectPath
        self.roster = roster
        self.onSaved = onSaved
        creating = draft.creating
        _requestingChanges = State(initialValue: draft.requestingChanges)
        let limit = UserDefaults.standard.double(forKey: TaskMeter.budgetKey(projectPath, draft.task.id))
        _budget = State(initialValue: limit > 0 ? limit : nil)
        _base = State(initialValue: draft.task)
        _task = State(initialValue: draft.task)
    }

    /// Agents of the chosen room; of the whole project, with their rooms, when no room is chosen.
    private var agents: [RoomAgent] {
        guard let room = task.roomID else { return roster.agents }
        return roster.agents(in: room)
    }

    private func label(_ agent: RoomAgent) -> String {
        guard task.roomID == nil, let room = roster.room(of: agent) else { return agent.name }
        return "\(agent.name) · \(room.name)"
    }

    private var canSave: Bool {
        !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (!requestingChanges || !changes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(creating ? "New Task" : "Edit Task")
                .font(.title3.weight(.semibold))
                .padding([.horizontal, .top], 20)
            Form {
                if !creating && base.status == .done {
                    Toggle("Request Changes", isOn: $requestingChanges)
                    if requestingChanges {
                        TextField("Changes needed", text: $changes, axis: .vertical)
                            .lineLimit(3...8)
                        Text("Returns this task to To Do and keeps the previous result in its history.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let revisions = task.revisions {
                    DisclosureGroup("Change history (\(revisions.count))") {
                        ForEach(revisions.indices, id: \.self) { index in
                            if let result = revisions[index].previousResult {
                                Text("Previous result: \(result)")
                            }
                            Text("Requested changes: \(revisions[index].request)")
                        }
                    }
                }
                TextField("Title", text: $task.title)
                    .focused($titleFocused)
                TextField("Description", text: $task.description, axis: .vertical)
                    .lineLimit(3...8)
                TextField("Result", text: $task.resultText, axis: .vertical)
                    .lineLimit(2...8)
                Picker("Room", selection: roomBinding) {
                    Text("None").tag(String?.none)
                    ForEach(roster.rooms) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Assignee", selection: $task.agentID) {
                    Text("None").tag(String?.none)
                    ForEach(agents) { Text(label($0)).tag(Optional($0.id)) }
                }
                if let hint {
                    Text(hint).font(.callout).foregroundStyle(.orange)
                }
                Text("New unassigned tasks use project automation first, then go to the project manager or room lead.")
                    .font(.callout).foregroundStyle(.secondary)
                TextField("Task budget, $", value: $budget, format: .number.precision(.fractionLength(0...4)),
                          prompt: Text("No limit"))
                Text("Estimated at API rates while In Progress. Tasks running on the same agent split its usage equally.")
                    .font(.caption).foregroundStyle(.secondary)
                if !requestingChanges {
                    Picker("Status", selection: $task.status) {
                        ForEach(ProjectTask.Status.allCases, id: \.self) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                }
            }
            .formStyle(.grouped)
            if let conflict {
                HStack {
                    Label("Task changed elsewhere", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    Spacer()
                    Button("Reload") {
                        base = conflict
                        task = conflict
                        requestingChanges = false
                        self.conflict = nil
                        error = nil
                    }
                    Button("Overwrite") {
                        base = conflict
                        self.conflict = nil
                        save()
                    }
                    .disabled(requestingChanges)
                }
                .padding(.horizontal, 20)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .padding(.horizontal, 20)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(requestingChanges ? "Request Changes" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .controlSize(.large)
            .padding(20)
        }
        .frame(width: 480)
        .onAppear { titleFocused = !requestingChanges }
    }

    /// Changing the room drops an assignee who is not in the new one, and says so.
    private var roomBinding: Binding<String?> {
        Binding(get: { task.roomID }, set: { room in
            task.roomID = room
            if let agent = task.agentID, !agents.contains(where: { $0.id == agent }) {
                task.agentID = nil
                hint = "The assignee is not in this room, so the task is unassigned."
            } else {
                hint = nil
            }
        })
    }

    private func save() {
        if let budget, !budget.isFinite || budget < 0 {
            error = "Enter a nonnegative budget."
            return
        }
        task.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            // The task may have been changed from the CLI while the editor was open.
            if !creating {
                guard let current = try store.projectTasks(projectPath).first(where: { $0.id == base.id }) else {
                    error = "This task no longer exists. Close the editor and reopen the list."
                    return
                }
                guard current == base else {
                    conflict = current
                    return
                }
            }
            var updated = task
            if requestingChanges {
                updated.status = base.status
                updated = try updated.requestingChanges(changes)
            }
            try store.saveProjectTask(updated, project: projectPath, creating: creating)
            UserDefaults.standard.set(budget ?? 0, forKey: TaskMeter.budgetKey(projectPath, task.id))
            onSaved()
            dismiss()
        } catch {
            self.error = "Could not save the task: \(error.localizedDescription)"
        }
    }
}
