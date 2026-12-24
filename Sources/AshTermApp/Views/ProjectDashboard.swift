import AppKit
import AshCore
import SwiftUI

/// The views of a project, switched by the control under the header.
enum ProjectTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case tasks = "Tasks"
    case services = "Services"
    case chat = "Chat"
    case memory = "Memory"
    var id: String { rawValue }

    /// Where the choice is kept, shared by every project.
    static let key = "projectTab"
}

/// The overview of one project: where it stands, its repository, spending and agents.
struct ProjectDashboard: View {
    let projectPath: String
    @Environment(SessionStore.self) private var store
    @State private var state = ProjectState()
    @State private var git: GitStatus?
    @State private var commits: [GitInspector.Commit] = []
    @State private var month = ProjectSpend()
    @State private var monthShares: [ProjectSpend.AgentShare] = []
    @State private var allTime = ProjectSpend()
    @State private var limits: UsageLimits?
    @State private var loaded = false
    @State private var error: String?
    @State private var removing: Removal?
    @State private var naming: RoomName?
    @State private var roomName = ""
    /// The room whose lead is being given the right to launch agents.
    @State private var leadLaunchRoom: Room?
    @State private var isWide = true
    /// Every room card has the width of the main column.
    @State private var roomWidth = RoomWidth.full
    @AppStorage(ProjectTab.key) private var tab = ProjectTab.overview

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
            if (error ?? store.roomError) != nil || store.relaunchNotice != nil {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    if let error = error ?? store.roomError {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(DesignTokens.danger)
                    }
                    if let notice = store.relaunchNotice {
                        Label(notice, systemImage: "info.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding([.horizontal, .top], DesignTokens.Spacing.lg)
                .frame(maxWidth: 1240, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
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
            case .services:
                ProjectServicesView(project: projectPath)
                    .id(projectPath)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
            case .overview:
                overview
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        // The project's toolbar as in docs/mockups/01-project.png: the views in the middle,
        // New room, and every other project action under the overflow menu.
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    ForEach(ProjectTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            ToolbarItem { launchMenu }
            ToolbarItem {
                Button("New room", systemImage: "plus.rectangle.on.rectangle") {
                    roomName = ""
                    naming = .new
                }
                .labelStyle(.titleOnly)
                .help("Create a room in this project")
            }
            ToolbarItem { projectMenu }
        }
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
        .sheet(item: $leadLaunchRoom) { LeadLaunchSheet(projectPath: projectPath, room: $0) }
    }

    /// Two columns as in docs/mockups/01-project.png: rooms on the left, the project's details on
    /// the right. A narrow window stacks the details under the rooms.
    private var overview: some View {
        ScrollView {
            Group {
                if isWide {
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.lg) {
                        mainColumn
                        detailsColumn.frame(width: 320)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                } else {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                        mainColumn
                        detailsColumn
                    }
                }
            }
            .padding(DesignTokens.Spacing.lg)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 860 } action: { isWide = $0 }
    }

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            overviewHeading
                .padding(.bottom, DesignTokens.Spacing.xs)
            ForEach(store.approvals(in: projectPath)) { ApprovalCard(approval: $0) }
            ForEach(roster.rooms) { room in
                roomCard(room)
                    .onGeometryChange(for: RoomWidth.self) { RoomWidth($0.size.width) } action: { roomWidth = $0 }
            }
            if roster.rooms.isEmpty {
                DashboardCard(title: "Rooms") {
                    Text("No rooms yet. Create one with New Room to add agents.").foregroundStyle(.secondary)
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
    }

    private var detailsColumn: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            detailsCard
            latestUpdateCard
            ServicesSummaryCard(project: projectPath) { tab = .services }
            budgetCard
            limitsCard
            ProjectResources(project: projectPath, roster: roster).id(projectPath)
        }
    }

    // MARK: Header

    /// `Project overview` with the counts under it and the pause of the whole project.
    private var overviewHeading: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text("Project overview")
                    .font(.system(size: DesignTokens.TextSize.page, weight: .semibold))
                Text(counts)
                    .font(.system(size: DesignTokens.TextSize.body))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: DesignTokens.Spacing.sm)
            if !store.closedAgents(projectPath).isEmpty {
                Button("Launch all agents") { store.relaunchAll(in: projectPath) }
                    .controlSize(.large)
                    .help("Start every closed agent of the project, each on its own role and model")
            }
            if !roster.agents.isEmpty {
                let allPaused = roster.rooms.allSatisfy { $0.isPaused == true }
                Button(allPaused ? "Resume project" : "Pause project") {
                    store.setPaused(!allPaused, project: projectPath)
                }
                .controlSize(.large)
                .help(allPaused ? "Resume every room of the project" : "Pause every agent: processes freeze and no tokens are spent")
            }
        }
    }

    /// `2 rooms · 5 agents · 2 leads`.
    private var counts: String {
        let leads = roster.agents.filter { roster.isLead($0) }.count
        return [Format.count(roster.rooms.count, "room", "rooms"),
                Format.count(roster.agents.count, "agent", "agents"),
                Format.count(leads, "lead", "leads")].joined(separator: " · ")
    }

    /// The launch split button of docs/mockups/43-project-actions.png: a click starts the default
    /// preset, the menu holds the other presets, the folder session and Finder.
    private var launchMenu: some View {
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
            Text(AgentCatalog.defaultPreset.title)
        } primaryAction: {
            store.quickLaunch(AgentCatalog.defaultPreset, in: projectPath)
        }
        .fixedSize()
        .help("Launch \(AgentCatalog.defaultPreset.title) in the project; the menu has the other agents")
    }

    /// Project actions that have no button of their own.
    private var projectMenu: some View {
        Menu {
            Button("Launch All Agents", systemImage: "play.circle") { store.relaunchAll(in: projectPath) }
                .disabled(store.closedAgents(projectPath).isEmpty)
            let allPaused = roster.rooms.allSatisfy { $0.isPaused == true }
            Button(allPaused ? "Resume Project" : "Pause Project", systemImage: allPaused ? "play.fill" : "pause.fill") {
                store.setPaused(!allPaused, project: projectPath)
            }
            .disabled(roster.agents.isEmpty)
            Divider()
            Button("New Room…", systemImage: "plus.rectangle.on.rectangle") {
                roomName = ""
                naming = .new
            }
            Button("Open a Session in the Folder", systemImage: "terminal") { store.newSession(in: projectPath) }
            Button("Copy Path", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(projectPath, forType: .string)
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .help("Launch all agents, pause the project, new room, open a session in the folder")
    }

    // MARK: Cards

    /// Stage, the repository and the folder.
    private var detailsCard: some View {
        DashboardCard(title: "Project details") {
            DetailRow("Stage") {
                Picker("Stage", selection: stageBinding) {
                    Text("Not chosen").tag(ProjectStage?.none)
                    ForEach(ProjectStage.allCases) { Text(LocalizedStringKey($0.title)).tag(Optional($0)) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .fixedSize()
            }
            if let git {
                DetailRow("Branch") {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Text(git.branch ?? "detached").lineLimit(1).truncationMode(.middle)
                        if git.ahead > 0 { Text("↑\(git.ahead)").foregroundStyle(.secondary) }
                        if git.behind > 0 { Text("↓\(git.behind)").foregroundStyle(.secondary) }
                    }
                }
                DetailRow("Changes") {
                    Text(git.isDirty ? Format.count(changedFiles(git), "file", "files") : "None")
                        .help(changes(git))
                }
            } else {
                DetailRow("Git") {
                    Text(loaded ? "Not a repository" : "Reading…").foregroundStyle(.secondary)
                }
            }
            DetailRow("Folder") {
                Text(Format.abbreviatePath(projectPath))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(projectPath)
                    .textSelection(.enabled)
            }
            if !commits.isEmpty {
                Divider()
                ForEach(commits) { commit in
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Text(commit.subject).lineLimit(1)
                        Spacer(minLength: DesignTokens.Spacing.xxs)
                        Text(Format.relative(commit.date))
                            .foregroundStyle(.secondary)
                            .layoutPriority(1)
                    }
                    .font(.system(size: DesignTokens.TextSize.caption))
                    .help(commit.id)
                }
            }
        }
    }

    /// The last status an agent left for the project.
    private var latestUpdateCard: some View {
        DashboardCard(title: "Latest update") {
            if let note = state.note {
                Text("\(note.author) · \(Format.relative(note.date))")
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .foregroundStyle(.secondary)
                Text(note.text)
                    .font(.system(size: DesignTokens.TextSize.body))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Agents have not left a status yet.").foregroundStyle(.secondary)
            }
        }
    }

    /// Variant D of docs/mockups/46-budget.html.
    private var budgetCard: some View {
        MonthlyBudgetCard(project: projectPath, agents: roster.agents, month: month, shares: monthShares,
                          allTime: allTime, budget: state.monthlyBudgetUSD.flatMap { $0 > 0 ? $0 : nil }) { value in
            update { $0.monthlyBudgetUSD = value }
        }
        .id(projectPath)
    }

    private var limitsCard: some View {
        DashboardCard(title: "Claude Code limits") {
            if let limits {
                if let window = limits.fiveHour { limitRow("Current session", window) }
                if let window = limits.sevenDay { limitRow("This week", window) }
                Text("Shared by the account. Updated \(Format.relative(limits.updatedAt)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Appear after the first answer of a Claude Code launched from ashTerm on a Pro or Max subscription.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Toggle("Fall back to a local model", isOn: fallbackBinding)
                .toggleStyle(.switch)
                .help("When an agent's paid limits run out, restart it on the local model from Settings → Agents, resuming its conversation")
            ForEach(store.fallenBack(projectPath)) { agent in
                HStack(spacing: DesignTokens.Spacing.xs) {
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
                    Spacer(minLength: DesignTokens.Spacing.xxs)
                    Button("Switch Back") { store.switchBack(agent, project: projectPath) }
                        .controlSize(.small)
                        .help("Restart the agent on \(agent.fallback?.model ?? agent.fallback?.presetID ?? "its own model")")
                }
            }
        }
    }

    private func limitRow(_ title: LocalizedStringKey, _ window: UsageLimits.Window) -> some View {
        // Once the window has reset, the last reported share says nothing.
        let expired = window.resetsAt.map { $0 < Date() } ?? false
        let used = expired ? 0 : min(window.usedPercent, 100)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            DetailRow(title) {
                Text(expired ? "Window has reset" : "\(Int(used.rounded()))% used").monospacedDigit()
            }
            ProgressView(value: used / 100)
                .tint(used >= 90 ? DesignTokens.danger : used >= 70 ? DesignTokens.Status.attention : DesignTokens.Status.working)
            if let resets = window.resetsAt, !expired {
                Text("Resets \(Format.relative(resets))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// A room as in docs/mockups/44-room-launch.html: name and size, Add agent, Launch All, pause,
    /// and the rest (election, rename, delete) under the overflow menu.
    private func roomCard(_ room: Room) -> some View {
        let agents = roster.agents(in: room.id)
        let paused = room.isPaused == true
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Text(room.name)
                    .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
                    .lineLimit(1)
                Text(roomSubtitle(room, agents: agents))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: DesignTokens.Spacing.xs)
                Button { store.presentedSheet = .addAgent(projectPath, room: room.id) } label: {
                    Text("Add agent").frame(minHeight: 20)
                }
                .controlSize(.large)
                .help("Add an agent to the room")
                launchAllButton(room, agents: agents)
                Button(paused ? "Resume Room" : "Pause Room", systemImage: paused ? "play.fill" : "pause.fill") {
                    store.setPaused(!paused, room: room, project: projectPath)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(paused ? DesignTokens.Status.attention : DesignTokens.textSecondary)
                .frame(width: 32, height: 32)
                .disabled(agents.isEmpty && !paused)
                .help(paused ? "Resume the room" : "Pause the room: processes freeze and no tokens are spent")
                Menu {
                    Button("Elect a Lead", systemImage: "star") {
                        store.startElection(in: room.id, project: projectPath)
                    }
                    .disabled(agents.count < 2)
                    Button("Lead Can Launch Agents…", systemImage: "play.circle") { leadLaunchRoom = room }
                    Divider()
                    Button("Rename…", systemImage: "pencil") {
                        roomName = room.name
                        naming = .rename(room)
                    }
                    Button("Delete Room…", systemImage: "trash", role: .destructive) { removing = .room(room) }
                        .disabled(roster.rooms.count < 2)
                } label: {
                    Label("Room Actions", systemImage: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .labelStyle(.iconOnly)
                .fixedSize()
                .frame(width: 32, height: 32)
                .help("Elect a lead (spends a few tokens), let the lead launch agents, rename or delete the room")
            }
            .padding(.bottom, DesignTokens.Spacing.sm)
            if agents.isEmpty {
                Divider()
                Text("Nobody in the room yet.")
                    .foregroundStyle(.secondary)
                    .padding(.top, DesignTokens.Spacing.sm)
            }
            ForEach(agents) { agent in
                Divider()
                RoomAgentRow(agent: agent, projectPath: projectPath, isCompact: roomWidth != .full) { removing = .agent(agent) }
                    .padding(.vertical, DesignTokens.Spacing.sm)
            }
            AgentUsageBreakdown(project: projectPath, roomID: room.id, agents: agents)
                .id(projectPath)
        }
        .padding(DesignTokens.Spacing.md)
        .dashboardCardBackground()
    }

    /// Starts every closed agent of the room; a narrow card keeps only the icon.
    @ViewBuilder private func launchAllButton(_ room: Room, agents: [RoomAgent]) -> some View {
        let problem = launchAllProblem(room, agents: agents)
        let button = Button { store.relaunchAll(in: projectPath, room: room) } label: {
            Label("Launch All", systemImage: "play.fill").frame(minHeight: 20)
        }
        .controlSize(.large)
        .disabled(problem != nil)
        .help(problem ?? InterfaceLanguage.current.text("Launch every closed agent of the room"))
        if roomWidth == .narrow {
            button.labelStyle(.iconOnly)
        } else {
            button.labelStyle(.titleAndIcon)
        }
    }

    /// Why Launch All has nothing to start, if so.
    private func launchAllProblem(_ room: Room, agents: [RoomAgent]) -> String? {
        let language = InterfaceLanguage.current
        if agents.isEmpty { return language.text("Nobody in the room yet.") }
        if room.isPaused == true { return language.text("Resume the room first") }
        if !store.closedAgents(projectPath, room: room).isEmpty { return nil }
        let closed = agents.filter { store.session(for: $0) == nil }
        return closed.lazy.compactMap { store.relaunchProblem($0, project: projectPath) }.first
            ?? language.text("All agents are already running")
    }

    /// `3 agents`, with what the room is doing when it matters.
    private func roomSubtitle(_ room: Room, agents: [RoomAgent]) -> String {
        var parts = [Format.count(agents.count, "agent", "agents")]
        if room.isPaused == true {
            parts.append("paused")
        } else if room.isElecting == true {
            parts.append("electing a lead")
        }
        return parts.joined(separator: " · ")
    }

    private func changedFiles(_ git: GitStatus) -> Int {
        git.staged + git.modified + git.untracked + git.conflicted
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
        if tab == .overview { await store.services.refresh(path) }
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
        (month, monthShares, allTime) = await Task.detached(priority: .utility) {
            let history = ProjectSpend.History(records)
            return (history.spend(directories: directories, since: monthStart),
                    history.agents(directories: directories, since: monthStart),
                    history.spend(directories: directories))
        }.value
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

    /// One color per app, the same in the memory bar, the CPU bar and the legend.
    static let appColors: [Color] = [.blue, .purple, .green]
    static let otherColor = Color.gray
    /// Percent of one core from which CPU is marked as high.
    private static let highCPU = 70.0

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
        let apps = InspectorDigest.breakdown(rows.map(InspectorDigest.Item.init))
        let groups = apps.top + (apps.other.map { [$0] } ?? [])
        let colors = Array(Self.appColors.prefix(apps.top.count)) + (apps.other == nil ? [] : [Self.otherColor])
        let cpu = summaries.reduce(0) { $0 + $1.cpuPercent }
        let cores = InspectorDigest.coreScale(cpu)
        let isHigh = cpu >= Self.highCPU
        let paths = [project] + roster.agents.filter(\.worktree).map(\.directory)
        // Variant B of docs/mockups/45-resources.html, as the last card of the right column.
        DashboardCard(title: "Resources") {
            if live.isEmpty {
                Text("Nothing running. Start a session to see live usage.")
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .foregroundStyle(.secondary)
            } else {
                ResourceMeter(caption: cores == 1 ? "Bar scale: 100% = one core" : "Bar scale: \(cores) cores",
                              segments: [.init(share: cpu / Double(cores * 100),
                                               color: isHigh ? DesignTokens.Status.attention : .blue)]) {
                    if isHigh {
                        Label("CPU · High", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(DesignTokens.Status.attention)
                    } else {
                        Text("CPU")
                    }
                } value: {
                    Text(String(format: "%.1f%%", cpu))
                }
                .help("100% is one fully used CPU core.")
                ResourceMeter(caption: "Share by app, as below",
                              segments: ResourceBar.segments(groups.map { Double($0.bytes) }, colors: colors)) {
                    Text("Memory")
                } value: {
                    Text(Format.bytes(summaries.reduce(0) { $0 + $1.footprintBytes }))
                }
                .help("Combined memory footprint reported by macOS.")
            }
            ProjectDiskRow(paths: paths).id(paths)
            if !groups.isEmpty {
                Divider()
                Text("Top apps by CPU and memory")
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .foregroundStyle(.secondary)
                ResourceBar(segments: ResourceBar.segments(groups.map(\.cpu), colors: colors), height: 12)
                ForEach(Array(zip(groups, colors).enumerated()), id: \.offset) { index, item in
                    let (app, color) = item
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Group {
                            if index >= apps.top.count {
                                Text("Other apps")
                            } else {
                                Text(verbatim: app.count > 1 ? "\(app.name) × \(app.count)" : app.name)
                            }
                        }
                        .lineLimit(1)
                        Spacer(minLength: DesignTokens.Spacing.xs)
                        Text(String(format: "%.1f%%", app.cpu) + " · " + Format.bytes(app.bytes))
                            .monospacedDigit()
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .accessibilityElement(children: .combine)
                }
            }
            if !live.isEmpty {
                Divider()
                DetailRow("Processes") {
                    Text("\(rows.count) · \(Format.count(agents.count, "agent", "agents"))").monospacedDigit()
                }
            }
            if !agents.isEmpty {
                DetailRow("Reported models") {
                    Text(models.isEmpty ? "Not reported" : models.joined(separator: ", "))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(models.joined(separator: ", "))
                }
            }
            if !ports.isEmpty {
                let list = ports.map { ":\($0)" }.joined(separator: "  ")
                DetailRow("Ports") {
                    Text(list).lineLimit(1).help(list).textSelection(.enabled)
                }
            }
            if !live.isEmpty {
                if showAll {
                    Divider()
                    ForEach(live) { session in ProjectSessionLink(session: session) }
                }
                Button(showAll ? "Hide sessions" : "Show all \(Format.count(live.count, "session", "sessions"))") {
                    showAll.toggle()
                }
                .buttonStyle(.link)
            }
            Text("Live usage covers running ashTerm sessions only. Open a session for its processes and port owners.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A title and its value over a bar, with the meaning of the bar under it.
private struct ResourceMeter<Title: View, Value: View>: View {
    let caption: LocalizedStringKey
    let segments: [ResourceBar.Segment]
    @ViewBuilder var title: Title
    @ViewBuilder var value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                title.lineLimit(1)
                Spacer(minLength: DesignTokens.Spacing.xs)
                value.fontWeight(.semibold).monospacedDigit()
            }
            .font(.system(size: DesignTokens.TextSize.body))
            ResourceBar(segments: segments)
            Text(caption)
                .font(.system(size: DesignTokens.TextSize.caption))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A horizontal bar of colored parts. The numbers are always in the text beside it.
private struct ResourceBar: View {
    struct Segment {
        let share: Double
        let color: Color
    }

    let segments: [Segment]
    var height: CGFloat = 8

    static func segments(_ values: [Double], colors: [Color]) -> [Segment] {
        zip(InspectorDigest.shares(values), colors).map { Segment(share: $0, color: $1) }
    }

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    segment.color.frame(width: proxy.size.width * min(max(segment.share, 0), 1))
                }
            }
        }
        .frame(height: height)
        .background(.quaternary)
        .clipShape(.capsule)
        .accessibilityHidden(true)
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
        DetailRow("Project on disk") {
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

/// One agent waiting for the user, as its own card (docs/mockups/01-project.png): who, where,
/// since when, what it asks, and Open, Reject, Approve.
private struct ApprovalCard: View {
    let approval: PendingApproval
    @Environment(SessionStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: approval.icon ?? "exclamationmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DesignTokens.Status.attention)
                    .frame(width: 36, height: 36)
                    .background(DesignTokens.Status.attention.opacity(0.16), in: .rect(cornerRadius: DesignTokens.Radius.card))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(approval.title) \(approval.keys == nil ? "needs you" : "needs approval")")
                        .font(.system(size: DesignTokens.TextSize.emphasizedRow, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        if let room = approval.room { Text(room + " ·") }
                        Text("waiting \(Text(approval.since, style: .relative))").monospacedDigit()
                    }
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            // The question wraps; the buttons drop under it when the card runs out of width.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                    question
                    Spacer(minLength: DesignTokens.Spacing.xs)
                    actions
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                    question
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Spacer(minLength: 0)
                        actions
                    }
                }
            }
        }
        .padding(DesignTokens.Spacing.md)
        .dashboardCardBackground()
    }

    private var question: some View {
        Text(approval.question ?? "Needs your attention")
            .font(.system(size: DesignTokens.TextSize.body))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Button("Open") { store.sidebarSelection = approval.sessionID }
                .help(approval.keys == nil ? "No menu to answer here: open the session to reply" : "Open the session")
            if approval.keys != nil {
                Button("Reject") { store.answer(approval, approve: false) }
                    .help("Decline: the agent backs out and waits for your words")
                Button("Approve") { store.answer(approval, approve: true) }
                    .buttonStyle(.borderedProminent)
                    .help("Allow once: the agent's first choice")
            }
        }
        .controlSize(.large)
        .fixedSize()
    }
}

/// Subscription and API usage of the month side by side, and the month split by agent.
/// The budget counts API cost only; a subscription has no bill, so it is shown in tokens.
private struct MonthlyBudgetCard: View {
    let project: String
    let agents: [RoomAgent]
    let month: ProjectSpend
    let shares: [ProjectSpend.AgentShare]
    let allTime: ProjectSpend
    let budget: Double?
    let save: (Double?) -> Void
    @State private var isEditing = false
    @State private var showsAgents = false

    private var status: BudgetStatus? { budget.map { BudgetStatus(spent: month.apiUSD, budget: $0) } }

    var body: some View {
        DashboardCard(title: "Monthly budget") {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
                subscriptionTile
                apiTile
            }
            .fixedSize(horizontal: false, vertical: true)
            if let status, !isEditing { progress(status) }
            Divider()
            agentSection
        }
    }

    // MARK: Tiles

    private var subscriptionTile: some View {
        tile {
            Text("Subscription · this month").foregroundStyle(.secondary)
            figure(Format.tokens(month.subscriptionTokens) + " tok")
                .foregroundStyle(month.subscriptionTokens > 0 ? DesignTokens.Status.waiting : Color.primary)
            Text("Not counted in the budget").foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var apiTile: some View {
        tile {
            Text("API · this month").foregroundStyle(.secondary)
            figure(Self.dollars(month.apiUSD))
            if isEditing {
                BudgetEditor(value: budget) { value in
                    isEditing = false
                    if value != budget { save(value) }
                } cancel: {
                    isEditing = false
                }
            } else if let status {
                Text("of \(Self.budget(status.budget))").foregroundStyle(.secondary)
                statusLabel(status)
            } else {
                Button("Set budget…") { isEditing = true }
                    .help("Set a monthly limit for API cost")
            }
        }
    }

    private func tile<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs, content: content)
            .font(.system(size: DesignTokens.TextSize.caption))
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: DesignTokens.Radius.badge))
    }

    private func figure(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    @ViewBuilder private func statusLabel(_ status: BudgetStatus) -> some View {
        switch status.level {
        case .normal:
            Text("\(status.percent)% used").foregroundStyle(.secondary)
        case .warning:
            Label("\(status.percent)% used", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(DesignTokens.Status.attention)
        case .over:
            Label(status.difference < 0.005 ? "Budget reached" : "Over budget by \(Self.dollars(status.difference))",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(DesignTokens.danger)
        }
    }

    private func progress(_ status: BudgetStatus) -> some View {
        let color: Color = switch status.level {
        case .normal: .blue
        case .warning: DesignTokens.Status.attention
        case .over: DesignTokens.danger
        }
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            ResourceBar(segments: [.init(share: status.spent / status.budget, color: color)])
            HStack {
                if status.level != .over {
                    Text("\(Self.dollars(status.difference)) left").monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: DesignTokens.Spacing.xs)
                Button("Edit budget") { isEditing = true }
            }
            .font(.system(size: DesignTokens.TextSize.caption))
        }
    }

    /// Cents matter next to a budget, unlike in the compact `Format.dollars`.
    private static func dollars(_ value: Double) -> String { String(format: "$%.2f", value) }
    private static func budget(_ value: Double) -> String { "$" + BudgetInput.format(value) }

    // MARK: Agents

    private struct Line: Identifiable {
        let id: String
        let name: String
        let spend: ProjectSpend
        let share: Double
        let color: Color
    }

    /// The three heaviest agents have a color; everyone else shares the gray part of the bar.
    private var lines: [Line] {
        let used = shares.filter { $0.spend.tokens > 0 }
        // Agents that have left the project are still named in the ledger.
        let ledger = AgentUsageLedger(data: UserDefaults.standard.data(forKey: AgentUsageLedger.key(project))).rows()
        var names = Dictionary(ledger.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for agent in agents { names[agent.id] = agent.name }
        var colors = ProjectResources.appColors[...]
        return zip(used, InspectorDigest.shares(used.map { Double($0.spend.tokens) })).map { item, share in
            let name = item.agentID.map { names[$0] ?? InterfaceLanguage.current.text("Removed agent") }
                ?? InterfaceLanguage.current.text("Sessions outside rooms")
            let color = item.agentID == nil ? nil : colors.popFirst()
            return Line(id: item.agentID ?? "", name: name, spend: item.spend, share: share,
                        color: color ?? ProjectResources.otherColor)
        }
    }

    @ViewBuilder private var agentSection: some View {
        let lines = lines
        if lines.isEmpty {
            Text("No agent usage yet this month")
                .font(.system(size: DesignTokens.TextSize.metadata))
                .foregroundStyle(.secondary)
        } else {
            Button { showsAgents.toggle() } label: {
                HStack {
                    Text("Usage by agent · this month")
                    Spacer(minLength: DesignTokens.Spacing.xs)
                    Image(systemName: showsAgents ? "chevron.down" : "chevron.right").imageScale(.small)
                        .accessibilityHidden(true)
                }
                .font(.system(size: DesignTokens.TextSize.metadata))
                .foregroundStyle(.secondary)
                .frame(minHeight: 28)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsAgents ? Text("Expanded") : Text("Collapsed"))
            // Gray parts go last, whatever their size.
            let gray = ProjectResources.otherColor
            ResourceBar(segments: (lines.filter { $0.color != gray } + lines.filter { $0.color == gray })
                .map { .init(share: $0.share, color: $0.color) }, height: 10)
            if showsAgents {
                ForEach(lines) { row($0) }
                let silent = agents.filter { agent in !lines.contains { $0.id == agent.id } }
                if !silent.isEmpty {
                    caption(Text("No usage reported: \(silent.map(\.name).joined(separator: ", "))"))
                }
                caption(Text("Only Claude Code reports usage."))
            } else {
                caption(summary(lines))
            }
        }
        if allTime.tokens > 0 {
            caption(Text("All time: \(Self.detail(allTime))"))
        }
    }

    /// `dev-prog 48% · dev-design 30% · 2 more`.
    private func summary(_ lines: [Line]) -> Text {
        let top = lines.prefix(2).map { "\($0.name) \(Int(($0.share * 100).rounded()))%" }.joined(separator: " · ")
        let rest = lines.count - 2
        return rest > 0 ? Text("\(top) · \(rest) more") : Text(verbatim: top)
    }

    private func row(_ line: Line) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            RoundedRectangle(cornerRadius: 2).fill(line.color).frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(verbatim: line.name).lineLimit(1).truncationMode(.middle).help(line.name)
            Spacer(minLength: DesignTokens.Spacing.xs)
            Text(verbatim: Self.detail(line.spend)).monospacedDigit().lineLimit(1).layoutPriority(1)
        }
        .font(.system(size: DesignTokens.TextSize.metadata))
        .accessibilityElement(children: .combine)
    }

    private static func detail(_ spend: ProjectSpend) -> String {
        Format.tokens(spend.tokens) + " tok" + (spend.apiUSD > 0 ? " · " + dollars(spend.apiUSD) + " API" : "")
    }

    private func caption(_ text: Text) -> some View {
        text.font(.system(size: DesignTokens.TextSize.caption))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The budget field, open only while the budget is being changed. Return or leaving the field
/// saves, Esc cancels, an empty field clears the budget; a wrong number keeps the field open.
private struct BudgetEditor: View {
    let value: Double?
    let commit: (Double?) -> Void
    let cancel: () -> Void
    @State private var text = ""
    @State private var isInvalid = false
    /// Closing the field takes its focus away, which must not save it again, or after Esc.
    @State private var isClosed = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            TextField("Monthly budget, $", text: $text, prompt: Text("No budget"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .font(.system(size: DesignTokens.TextSize.metadata))
                .focused($focused)
                .overlay {
                    if isInvalid { RoundedRectangle(cornerRadius: DesignTokens.Radius.badge).stroke(DesignTokens.danger) }
                }
                .onChange(of: text) { isInvalid = false }
                .onSubmit(apply)
                .onExitCommand {
                    isClosed = true
                    cancel()
                }
                .onChange(of: focused) { _, isFocused in if !isFocused { apply() } }
            if isInvalid {
                Text("Enter a number, e.g. 50").foregroundStyle(DesignTokens.danger)
            }
        }
        .onAppear {
            text = BudgetInput.format(value)
            focused = true
        }
    }

    private func apply() {
        guard !isClosed else { return }
        switch BudgetInput.parse(text) {
        case .clear: close(nil)
        case .amount(let number): close(number)
        case .invalid: isInvalid = true
        }
    }

    private func close(_ value: Double?) {
        isClosed = true
        commit(value)
    }
}

// BudgetInput begin
/// What the user typed into the budget field: `120`, `$120.50`, `120,5`, or nothing to clear it.
enum BudgetInput {
    enum Parsed: Equatable {
        case clear
        case amount(Double)
        case invalid
    }

    static func parse(_ text: String) -> Parsed {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "$ "))
            .replacingOccurrences(of: ",", with: ".")
        if trimmed.isEmpty { return .clear }
        guard let number = Double(trimmed), number.isFinite, number >= 0 else { return .invalid }
        return number == 0 ? .clear : .amount(number)
    }

    static func format(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }
}

/// How much of the monthly budget is gone.
struct BudgetStatus: Equatable {
    enum Level { case normal, warning, over }

    let spent: Double
    let budget: Double

    var level: Level { spent >= budget ? .over : spent >= budget * 0.8 ? .warning : .normal }
    /// Rounded down, so 100% never shows before the budget is reached.
    var percent: Int { Int(min(spent / budget * 100 + 1e-9, 1_000_000)) }
    /// Dollars left, or the excess once the budget is reached.
    var difference: Double { abs(budget - spent) }
}
// BudgetInput end

/// A titled block of the dashboard: 16 pt padding, 10 pt corners, a raised surface with a hairline.
struct DashboardCard<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text(title)
                .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(DesignTokens.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .dashboardCardBackground()
    }
}

/// A label on the left and its value on the right, as in the details cards of 2.0.
struct DetailRow<Value: View>: View {
    let title: Text
    @ViewBuilder var value: Value

    init(_ title: LocalizedStringKey, @ViewBuilder value: () -> Value) {
        self.title = Text(title)
        self.value = value()
    }

    init(verbatim title: String, @ViewBuilder value: () -> Value) {
        self.title = Text(verbatim: title)
        self.value = value()
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            title.foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: DesignTokens.Spacing.xs)
            value
        }
        .font(.system(size: DesignTokens.TextSize.body))
    }
}

extension View {
    /// The surface of a 2.0 card; opaque when Reduce Transparency is on, because it already is.
    func dashboardCardBackground() -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: DesignTokens.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).strokeBorder(Color(nsColor: .separatorColor)))
    }
}


// MARK: - Tasks

extension ProjectTask.Status {
    var localizedLabel: String {
        InterfaceLanguage.current.text(LocalizedStringResource(String.LocalizationValue(label)))
    }

    var icon: String {
        switch self {
        case .todo: "circle"
        case .inProgress: "arrow.triangle.2.circlepath"
        case .blocked: "exclamationmark.circle"
        case .done: "checkmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .todo: .secondary
        case .inProgress: .accentColor
        case .blocked: DesignTokens.Status.attention
        case .done: DesignTokens.Status.working
        }
    }
}

private struct ProjectAutomation: View {
    let project: String
    @AppStorage private var assign: Bool
    @AppStorage private var review: Bool
    @AppStorage private var pause: Bool
    @AppStorage private var recover: Bool
    @AppStorage private var mode: String
    @AppStorage private var depth: Int
    @AppStorage private var parallel: Int

    init(project: String) {
        self.project = project
        _assign = AppStorage(wrappedValue: false, "autoAssign:" + project)
        _review = AppStorage(wrappedValue: false, "autoReview:" + project)
        _recover = AppStorage(wrappedValue: false, "recoverWork:" + project)
        _pause = AppStorage(wrappedValue: false, "pauseOnBudget:" + project)
        _mode = AppStorage(wrappedValue: DelegationPolicy.Mode.auto.rawValue, DelegationPolicy.modeKey(project))
        _depth = AppStorage(wrappedValue: DelegationPolicy.defaultDepth, DelegationPolicy.depthKey(project))
        _parallel = AppStorage(wrappedValue: DelegationPolicy.defaultParallel, DelegationPolicy.parallelKey(project))
    }

    var body: some View {
        Menu("Automation", systemImage: "gearshape") {
            Picker("Execution mode", selection: $mode) {
                Text("Auto").tag(DelegationPolicy.Mode.auto.rawValue)
                Text("Single Agent").tag(DelegationPolicy.Mode.single.rawValue)
                Text("Team").tag(DelegationPolicy.Mode.team.rawValue)
            }
            .pickerStyle(.menu)
            Picker("Delegation depth", selection: $depth) {
                ForEach(DelegationPolicy.range, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Parallel subtasks per task", selection: $parallel) {
                ForEach(DelegationPolicy.range, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.menu)
            Divider()
            Toggle("Auto-assign new tasks", isOn: $assign)
            Menu("Provider capacity") {
                ForEach(TaskQuotaProvider.allCases, id: \.self) { provider in
                    ProviderWeightPicker(provider: provider, project: project)
                }
            }
            Toggle("Request review on completion", isOn: $review)
            Toggle("Pause agents at budget limits", isOn: $pause)
            Toggle("Resume in-progress work at launch", isOn: $recover)
        }
        .fixedSize()
        .help("In Auto mode agents split only complex tasks into subtasks; a task sent back too often goes to a stronger model. Provider capacity is relative. Set a higher weight for an account with a larger quota. A task budget pauses its assignee. The monthly budget pauses all project agents.")
    }
}

private struct ProviderWeightPicker: View {
    let provider: TaskQuotaProvider
    @AppStorage private var weight: Int

    init(provider: TaskQuotaProvider, project: String) {
        self.provider = provider
        _weight = AppStorage(wrappedValue: 1, provider.weightKey(project))
    }

    var body: some View {
        Picker(provider.rawValue, selection: $weight) {
            ForEach([1, 2, 3, 4, 5, 10], id: \.self) { value in
                Text("\(value)×").tag(value)
            }
        }
        .pickerStyle(.menu)
    }
}

/// The project's task list: create, edit and set the status of tasks.
private struct ProjectTasksView: View {
    let projectPath: String
    @Environment(SessionStore.self) private var store
    @State private var tasks: [ProjectTask] = []
    @AppStorage private var usageData: Data?

    init(projectPath: String) {
        self.projectPath = projectPath
        _usageData = AppStorage(AgentUsageLedger.key(projectPath))
        _archiveDays = AppStorage(wrappedValue: ProjectTask.defaultArchiveDays, ProjectTask.archiveDaysKey(projectPath))
    }
    /// 0 never archives.
    @AppStorage private var archiveDays: Int
    @State private var showsArchive = false
    /// Moves on while the list is open, so tasks reach the archive without a reload.
    @State private var now = Date()
    @State private var loadError: String?
    @State private var editing: TaskDraft?
    @State private var isolatedTask: ProjectTask?
    /// The task a clicked notification led to, marked for a moment.
    @State private var highlighted: String?

    private var roster: Roster { store.rooms[projectPath] ?? Roster() }

    private var sorted: [ProjectTask] { tasks.sorted(by: ProjectTask.precedes) }

    private func isArchived(_ task: ProjectTask) -> Bool {
        task.isArchived(afterDays: archiveDays, at: now)
    }

    /// `5 tasks · 2 in progress · 1 blocked`, the archive aside.
    private var counts: String {
        var parts = [Format.count(tasks.filter { !isArchived($0) }.count, "task", "tasks")]
        let running = tasks.filter { $0.status == .inProgress }.count
        let blocked = tasks.filter { $0.status == .blocked }.count
        if running > 0 { parts.append("\(running) in progress") }
        if blocked > 0 { parts.append("\(blocked) blocked") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let ledger = AgentUsageLedger(data: usageData)
        return ScrollViewReader { proxy in
            list(ledger)
                .onChange(of: store.revealedTask, initial: true) { reveal(with: proxy) }
                .onChange(of: tasks) { reveal(with: proxy) }
        }
        .task(id: store.taskRevision) { reload() }
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(60))
            }
        }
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

    /// Scrolls to the task of a clicked notification once it is loaded, and opens its details.
    private func reveal(with proxy: ScrollViewProxy) {
        guard let id = store.revealedTask, let task = tasks.first(where: { $0.id == id }) else { return }
        store.revealedTask = nil
        if isArchived(task) { showsArchive = true }
        highlighted = id
        Task {
            // The row may only now be added, with the archive unfolded.
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation { proxy.scrollTo(id, anchor: .top) }
            try? await Task.sleep(for: .seconds(2))
            if highlighted == id { withAnimation { highlighted = nil } }
        }
    }

    private func list(_ ledger: AgentUsageLedger) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                header.padding(.bottom, DesignTokens.Spacing.xs)
                if let loadError {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.xs) {
                        Label(loadError, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(DesignTokens.danger)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Retry") { reload() }
                    }
                }
                if tasks.isEmpty && loadError == nil {
                    ContentUnavailableView {
                        Label("No tasks yet", systemImage: "checklist")
                    } description: {
                        Text("Create a task and optionally assign it to a room or an agent.")
                    } actions: {
                        Button("New Task") { editing = TaskDraft(task: ProjectTask(title: ""), creating: true) }
                    }
                    // In a scroll view it takes only its own width, and the stack would put it on the left.
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DesignTokens.Spacing.xl)
                } else {
                    let ordered = sorted
                    let open = ordered.filter { $0.status != .done }
                    let done = ordered.filter { $0.status == .done && !isArchived($0) }
                    if !open.isEmpty { taskCard("Open", open, ledger) }
                    if !done.isEmpty { taskCard("Done", done, ledger) }
                }
                // Outside the branch above: a new project can set the age before its first task.
                archiveCard(sorted.filter(isArchived), ledger)
            }
            .padding(DesignTokens.Spacing.lg)
        }
    }

    /// Title, counts and the list's tools, as in docs/mockups/41-tasks.png.
    private var header: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text("Tasks").font(.system(size: DesignTokens.TextSize.page, weight: .semibold))
                Text(counts)
                    .font(.system(size: DesignTokens.TextSize.body))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: DesignTokens.Spacing.sm)
            HStack(spacing: DesignTokens.Spacing.xs) {
                ProjectAutomation(project: projectPath).id(projectPath)
                VoiceTaskButton(project: projectPath, roster: roster) { task in
                    editing = TaskDraft(task: task, creating: true)
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                Button("Copy brief") { copyBrief() }
                    .disabled(loadError != nil)
                    .help("Copy the latest status and up to five tasks per status, including owners and task IDs.")
                Button("New task") { editing = TaskDraft(task: ProjectTask(title: ""), creating: true) }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
    }

    private func taskCard(_ title: String, _ list: [ProjectTask], _ ledger: AgentUsageLedger) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(title) · \(list.count)")
                .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, DesignTokens.Spacing.sm)
            taskRows(list, ledger)
        }
        .padding(DesignTokens.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCardBackground()
    }

    private func taskRows(_ list: [ProjectTask], _ ledger: AgentUsageLedger) -> some View {
        ForEach(list) { task in
            Divider()
            TaskRow(task: task, roster: roster, project: projectPath, usage: ledger.rows(taskID: task.id),
                    parentTitle: task.parentID.flatMap { id in tasks.first { $0.id == id }?.title },
                    isRevealed: highlighted == task.id,
                    action: rowAction(for: task),
                    open: { editing = TaskDraft(task: task, creating: false) },
                    menu: { actions(for: task) })
                .padding(.vertical, DesignTokens.Spacing.sm)
                .contentShape(Rectangle())
                .background(highlighted == task.id ? Color.accentColor.opacity(0.15) : .clear,
                            in: .rect(cornerRadius: 8))
                .contextMenu { actions(for: task) }
                .id(task.id)
        }
    }

    private func archiveTitle(_ count: Int) -> some View {
        Button {
            showsArchive.toggle()
        } label: {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: showsArchive ? "chevron.down" : "chevron.right")
                Text("Archive · \(count)")
                    .font(.system(size: DesignTokens.TextSize.section, weight: .semibold))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showsArchive ? "Expanded" : "Collapsed")
    }

    private var archiveSetting: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Toggle("Archive done tasks", isOn: Binding(
                get: { archiveDays > 0 },
                set: { archiveDays = $0 ? ProjectTask.defaultArchiveDays : 0 }))
                .toggleStyle(.checkbox)
                .help("Archived tasks are only folded away, never deleted. Turn this off to return them to Done.")
            if archiveDays > 0 {
                let days = Binding(get: { archiveDays }, set: {
                    archiveDays = min(max($0, ProjectTask.archiveDaysRange.lowerBound), ProjectTask.archiveDaysRange.upperBound)
                })
                Text("after")
                TextField("Days", value: days, format: .number)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 48)
                Stepper("Days", value: days, in: ProjectTask.archiveDaysRange)
                    .labelsHidden()
                Text(archiveDays == 1 ? "day" : "days")
            }
        }
        .fixedSize()
    }

    /// Done tasks past the project's age, folded away; the setting stays reachable when empty.
    private func archiveCard(_ list: [ProjectTask], _ ledger: AgentUsageLedger) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // A narrow window puts the setting under the title.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    archiveTitle(list.count)
                    Spacer(minLength: DesignTokens.Spacing.sm)
                    archiveSetting
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    archiveTitle(list.count)
                    archiveSetting
                }
            }
            if showsArchive {
                if list.isEmpty {
                    Text(archiveDays > 0 ? "No archived tasks." : "Archiving is off.")
                        .foregroundStyle(.secondary)
                        .padding(.top, DesignTokens.Spacing.sm)
                } else {
                    taskRows(list, ledger).padding(.top, DesignTokens.Spacing.xxs)
                }
            }
        }
        .padding(DesignTokens.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCardBackground()
    }

    /// The one action a row shows, when it applies (docs/mockups/SPEC-2.0-additions.md).
    private func rowAction(for task: ProjectTask) -> TaskRowAction? {
        if ProjectHandoff.worktreeBranch(for: task) != nil {
            return .init(title: "New worktree agent…", disabledReason: nil) { isolatedTask = task }
        }
        if task.status == .inProgress, let agent = roster.agents.first(where: { $0.id == task.agentID }),
           store.session(for: agent) == nil {
            let paused = roster.isPaused(agent)
            return .init(title: "Resume agent", disabledReason: paused ? "The agent is paused" : nil) {
                store.relaunch(agent, project: projectPath, resume: true)
            }
        }
        if task.status == .done {
            return .init(title: "Request changes…", disabledReason: nil) {
                editing = TaskDraft(task: task, creating: false, requestingChanges: true)
            }
        }
        return nil
    }

    /// The full list of a task's actions, for the overflow and the context menu.
    @ViewBuilder private func actions(for task: ProjectTask) -> some View {
        Button("Open…", systemImage: "square.and.pencil") { editing = TaskDraft(task: task, creating: false) }
        Button("Copy Task ID", systemImage: "number") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(task.id, forType: .string)
        }
        Divider()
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
            Button(LocalizedStringKey(status.label), systemImage: status.icon) { setStatus(status, of: task) }
                .disabled(status == task.status)
        }
    }

    private func copyBrief() {
        let brief = ProjectHandoff.brief(name: URL(fileURLWithPath: projectPath).lastPathComponent,
                                         status: ProjectState.load(project: projectPath).note?.text,
                                         tasks: tasks.filter { !isArchived($0) }, roster: roster)
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString([brief, ProjectMemory.context(project: projectPath)].filter { !$0.isEmpty }.joined(separator: "\n\n"), forType: .string) {
            loadError = "Could not copy the project brief."
        }
    }

    private func reload() {
        do {
            tasks = try store.projectTasks(projectPath)
            now = Date()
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
        var lines = [ProjectTaskStore.reviewHeader(for: task)]
        if let author, author.worktree { lines.append("Author’s worktree: \(author.directory)") }
        lines.append("Check the changes against the requirements and run relevant tests. Report findings with file locations, test results and any remaining risks. Leave the code unchanged.")
        return ProjectTask(title: String("Review · \(task.title)".prefix(ProjectTaskStore.maxTitleLength)),
                           description: ProjectTaskStore.reviewText(lines, for: task),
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

/// One task as in docs/mockups/41-tasks.png: status glyph, title and cost, status · room / assignee,
/// then the result (or the description), the row's one action and its overflow menu.
private struct TaskRowAction {
    let title: LocalizedStringKey
    let disabledReason: LocalizedStringKey?
    let perform: () -> Void
}

private struct TaskRow<Menu: View>: View {
    typealias Action = TaskRowAction

    let task: ProjectTask
    let roster: Roster
    let project: String
    let usage: [AgentUsageLedger.Row]
    /// The title of the task this one is a part of.
    let parentTitle: String?
    /// A clicked notification led here: the details open.
    let isRevealed: Bool
    let action: Action?
    let open: () -> Void
    @ViewBuilder let menu: () -> Menu
    @State private var showsDetails = false
    @Environment(SessionStore.self) private var store
    @AppStorage(InterfaceLanguage.preferenceKey) private var language = InterfaceLanguage.english

    private var assignee: String {
        let room = task.roomID.flatMap { id in roster.rooms.first { $0.id == id }?.name }
        let agent = task.agentID.flatMap { id in roster.agents.first { $0.id == id }?.name }
        if let agent { return [room, agent].compactMap { $0 }.joined(separator: " / ") }
        let recipient = ProjectTaskStore.recipient(for: task, roster: roster)?.name
        let who = recipient.map { language.text("Unassigned → \($0)") } ?? language.text("Unassigned")
        return [room, who].compactMap { $0 }.joined(separator: " · ")
    }

    /// `In progress · Main / Frontend · Agent not running`.
    private var subtitle: String {
        var parts = [task.status.localizedLabel, assignee]
        if task.status == .inProgress, let agent = roster.agents.first(where: { $0.id == task.agentID }),
           store.session(for: agent) == nil {
            parts.append(language.text("Agent not running"))
        }
        if let parentTitle { parts.append(language.text("Subtask of \(parentTitle)")) }
        return parts.joined(separator: " · ")
    }

    private var summary: String? {
        if let result = task.result { return language.text("Result: \(result)") }
        return task.description.isEmpty ? nil : task.description
    }

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
            Image(systemName: task.status.icon)
                .font(.system(size: 17))
                .foregroundStyle(task.status.color)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                // One layout for every status: the heading takes the free width and the action keeps
                // its place at the trailing edge, so changing the status never switches the row between
                // a side-by-side and a stacked layout.
                HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
                    heading
                        .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(0)
                    actionButton
                        .layoutPriority(1)
                }
                details
            }
            SwiftUI.Menu {
                menu()
            } label: {
                Label("Task Actions", systemImage: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
            .fixedSize()
            .frame(width: 32, height: 32)
            .help("All actions of the task")
        }
        .onChange(of: isRevealed, initial: true) { if isRevealed { showsDetails = true } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel([task.title, task.status.localizedLabel, assignee, summary].compactMap(\.self).joined(separator: ", "))
    }

    private var heading: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text(task.title)
                    .font(.system(size: DesignTokens.TextSize.emphasizedRow, weight: .medium))
                (Text(verbatim: task.id).monospaced() + Text(verbatim: " · " + subtitle))
                    .font(.system(size: DesignTokens.TextSize.body))
                    .foregroundStyle(.secondary)
                TaskSpendLabel(project: project, id: task.id, rows: usage, isStarted: task.status != .todo)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var details: some View {
        if let summary {
            DisclosureGroup(isExpanded: $showsDetails) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    if !task.description.isEmpty {
                        detail("Description", task.description)
                    }
                    if let result = task.result {
                        detail("Result", result)
                    }
                }
                .padding(.top, DesignTokens.Spacing.xxs)
            } label: {
                if showsDetails {
                    Text("Task details")
                } else {
                    Text(summary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: DesignTokens.TextSize.body))
        }
    }

    private func detail(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            Text(label).fontWeight(.medium)
            Text(value)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var actionButton: some View {
        if let action {
            Button(action.title, action: action.perform)
                .controlSize(.large)
                .fixedSize()
                .disabled(action.disabledReason != nil)
                .help(action.disabledReason ?? action.title)
        }
    }
}

/// Dollars only for reported API cost, tokens for a subscription, both when the usage is mixed.
enum SpendText {
    /// `nil` when there is neither: a zero would read as a measured, free run.
    static func summary(apiUSD: Double, subscriptionTokens: Int) -> String? {
        var parts: [String] = []
        if apiUSD > 0 { parts.append("≈ " + Format.dollars(apiUSD) + " API") }
        if subscriptionTokens > 0 { parts.append(Format.tokens(subscriptionTokens) + " subscription tok") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// What each agent used in a project, one of its rooms or one of its tasks.
struct AgentUsageBreakdown: View {
    var roomID: String?
    var taskID: String?
    /// Agents expected here: the ones without data are listed as such, not left to read as zero.
    let agents: [RoomAgent]
    @AppStorage private var data: Data?
    @State private var isExpanded = false

    init(project: String, roomID: String? = nil, taskID: String? = nil, agents: [RoomAgent]) {
        self.roomID = roomID
        self.taskID = taskID
        self.agents = agents
        _data = AppStorage(AgentUsageLedger.key(project))
    }

    var body: some View {
        let rows = AgentUsageLedger(data: data).rows(roomID: roomID, taskID: taskID)
        let missing = agents.filter { agent in !rows.contains { $0.id == agent.id } }
        if !rows.isEmpty || !missing.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    ForEach(rows) { line($0.name, detail($0)) }
                    ForEach(missing) { line($0.name, "Usage unavailable") }
                    Text("Counted since per-agent tracking began. Only Claude Code reports usage.")
                        .font(.system(size: DesignTokens.TextSize.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, DesignTokens.Spacing.xxs)
            } label: {
                let total = rows.reduce(0) { $0 + $1.tokens }
                Text("Usage by agent" + (total > 0 ? " · \(Format.tokens(total)) tok" : ""))
            }
            .font(.system(size: DesignTokens.TextSize.metadata))
        }
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sm) {
            Text(name).lineLimit(1).truncationMode(.middle).help(name)
            Spacer(minLength: DesignTokens.Spacing.xs)
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ row: AgentUsageLedger.Row) -> String {
        let tokens = Format.tokens(row.tokens) + " tok"
        // All of it on a subscription: the same number twice would say nothing new.
        if row.apiUSD == 0, row.subscriptionTokens == row.tokens, row.tokens > 0 { return tokens + " · subscription" }
        let split = SpendText.summary(apiUSD: row.apiUSD, subscriptionTokens: row.subscriptionTokens)
        return [tokens, split].compactMap(\.self).joined(separator: " · ")
    }
}

private struct TaskSpendLabel: View {
    /// The task's rows of the ledger, decoded once by the list rather than by every row.
    let rows: [AgentUsageLedger.Row]
    let isStarted: Bool
    @AppStorage private var amount: Double?
    @AppStorage private var limit: Double

    init(project: String, id: String, rows: [AgentUsageLedger.Row], isStarted: Bool) {
        self.rows = rows
        self.isStarted = isStarted
        _amount = AppStorage(TaskBudgetTree.spendKey(project, id))
        _limit = AppStorage(wrappedValue: 0, TaskBudgetTree.limitKey(project, id))
    }

    var body: some View {
        let text = text
        if !text.isEmpty {
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(TaskMeter.reached(amount ?? 0, limit: limit) ? Color.red : Color.secondary)
                .help("API cost and tokens observed while In Progress. Concurrent tasks share usage equally.")
        }
    }

    private var text: String {
        let spent = amount ?? 0
        let tokens = rows.reduce(0) { $0 + $1.tokens }
        let subscription = rows.reduce(0) { $0 + $1.subscriptionTokens }
        var parts: [String] = []
        if spent > 0 {
            parts.append("≈ " + Format.dollars(spent) + (limit > 0 ? " of " + Format.dollars(limit) : "") + " API")
        } else if limit > 0 {
            parts.append("API budget " + Format.dollars(limit))
        }
        if subscription > 0 {
            parts.append(Format.tokens(subscription) + " subscription tok")
        } else if spent == 0, tokens > 0 {
            parts.append(Format.tokens(tokens) + " tok")
        }
        if spent == 0, tokens == 0, isStarted { parts.append("Usage unavailable") }
        return parts.joined(separator: " · ")
    }
}

private extension ProjectTask {
    var resultText: String {
        get { result ?? "" }
        set { result = newValue.isEmpty ? nil : newValue }
    }

    var assignee: TaskAssignee {
        get { agentID.map(TaskAssignee.agent) ?? (staysUnassigned == true ? .nobody : .auto) }
        set {
            agentID = if case .agent(let id) = newValue { id } else { nil }
            staysUnassigned = newValue == .nobody ? true : nil
        }
    }
}

/// Who a task is for, as the editor offers it.
private enum TaskAssignee: Hashable {
    case auto, nobody
    case agent(String)
}

/// A multi-line field with left-aligned text where Return inserts a new line instead of
/// triggering the sheet's default button. It grows with its text up to `maxHeight`, then
/// scrolls inside, so the sheet's buttons stay on screen.
private struct LeadingTextEditor: View {
    let title: LocalizedStringKey
    @Binding var text: String
    let minHeight: CGFloat
    var maxHeight: CGFloat = 240
    /// The natural height of the text, measured from a hidden copy of it.
    @State private var textHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(4)
                .frame(height: min(max(textHeight, minHeight), maxHeight))
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)))
                .background(alignment: .topLeading) {
                    Text(text.isEmpty ? " " : text + "\n")
                        .font(.body)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(0)
                        .accessibilityHidden(true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
                }
        }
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
    @State private var dropTargeted = false
    @FocusState private var titleFocused: Bool

    init(draft: TaskDraft, projectPath: String, roster: Roster, onSaved: @escaping () -> Void) {
        self.projectPath = projectPath
        self.roster = roster
        self.onSaved = onSaved
        creating = draft.creating
        _requestingChanges = State(initialValue: draft.requestingChanges)
        let limit = UserDefaults.standard.double(forKey: TaskBudgetTree.limitKey(projectPath, draft.task.id))
        _budget = State(initialValue: limit > 0 ? limit : nil)
        _base = State(initialValue: draft.task)
        _task = State(initialValue: draft.task)
    }

    /// Agents of the chosen room; of the whole project, with their rooms, when no room is chosen.
    private var agents: [RoomAgent] {
        guard let room = task.roomID else { return roster.agents }
        return roster.agents(in: room)
    }

    private func label(_ agent: RoomAgent, isRunning: Bool) -> String {
        var parts = [agent.name]
        if task.roomID == nil, let room = roster.room(of: agent) { parts.append(room.name) }
        if !isRunning { parts.append(InterfaceLanguage.current.text("Not running")) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var assigneePicker: some View {
        let running = store.runningAgents(roster)
        let choices = roster.assignable(in: task.roomID, active: running, current: task.agentID)
        Picker("Assignee", selection: $task.assignee) {
            Text("Auto").tag(TaskAssignee.auto)
            Text("Nobody").tag(TaskAssignee.nobody)
            ForEach(choices) { Text(label($0, isRunning: running.contains($0.id))).tag(TaskAssignee.agent($0.id)) }
        }
        if !agents.contains(where: { running.contains($0.id) }) {
            Text(task.roomID == nil ? "No agents are running in this project. Launch one to assign the task to it."
                 : "No agents are running in this room. Launch one to assign the task to it.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var attachmentsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Attachments").font(.caption).foregroundStyle(.secondary)
            ForEach(task.attachments ?? [], id: \.self) { path in
                HStack {
                    Image(systemName: "paperclip")
                    Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                        .help(path)
                    Spacer()
                    Button {
                        task.attachments = (task.attachments ?? []).filter { $0 != path }
                        if task.attachments?.isEmpty == true { task.attachments = nil }
                    } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            Text(dropTargeted ? "Release to attach" : "Drag files here to attach them")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.4),
                                  style: StrokeStyle(lineWidth: 1, dash: [4])))
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                    for provider in providers {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url, url.isFileURL else { return }
                            DispatchQueue.main.async {
                                var files = task.attachments ?? []
                                if !files.contains(url.path) { files.append(url.path) }
                                task.attachments = files
                            }
                        }
                    }
                    return true
                }
        }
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
                        LeadingTextEditor(title: "Changes needed", text: $changes, minHeight: 60)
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
                VStack(alignment: .leading, spacing: 4) {
                    Text("Title").font(.caption).foregroundStyle(.secondary)
                    TextField("Title", text: $task.title, axis: .vertical)
                        .labelsHidden()
                        .lineLimit(1...4)
                        .multilineTextAlignment(.leading)
                        .focused($titleFocused)
                }
                LeadingTextEditor(title: "Description", text: $task.description, minHeight: 80)
                LeadingTextEditor(title: "Result", text: $task.resultText, minHeight: 50)
                attachmentsSection
                Picker("Room", selection: roomBinding) {
                    Text("None").tag(String?.none)
                    ForEach(roster.rooms) { Text($0.name).tag(Optional($0.id)) }
                }
                assigneePicker
                if let hint {
                    Text(hint).font(.callout).foregroundStyle(.orange)
                }
                Text("Auto: project automation picks an agent, or the project manager or room lead does. Nobody: the task waits until you choose an agent.")
                    .font(.callout).foregroundStyle(.secondary)
                TextField("Task API budget, $", value: $budget, format: .number.precision(.fractionLength(0...4)),
                          prompt: Text("No limit"))
                Text("Counts API cost while In Progress; subscription usage is shown in tokens. Tasks running on the same agent split its usage equally.")
                    .font(.caption).foregroundStyle(.secondary)
                if !creating {
                    AgentUsageBreakdown(project: projectPath, taskID: base.id,
                                        agents: base.status == .todo ? [] : agents.filter { $0.id == base.agentID })
                }
                if !requestingChanges {
                    Picker("Status", selection: $task.status) {
                        ForEach(ProjectTask.Status.allCases, id: \.self) { Label(LocalizedStringKey($0.label), systemImage: $0.icon).tag($0) }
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
        // Long text must not push Save and Cancel off a small screen: the form scrolls instead.
        .frame(width: 480)
        .frame(maxHeight: 780)
        .onAppear { titleFocused = !requestingChanges }
    }

    /// Changing the room drops an assignee who is not in the new one, and says so.
    private var roomBinding: Binding<String?> {
        Binding(get: { task.roomID }, set: { room in
            task.roomID = room
            if let agent = task.agentID, !agents.contains(where: { $0.id == agent }) {
                task.agentID = nil
                hint = "The assignee is not in this room, so the assignee is now Auto."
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
            UserDefaults.standard.set(budget ?? 0, forKey: TaskBudgetTree.limitKey(projectPath, task.id))
            onSaved()
            dismiss()
        } catch {
            self.error = "Could not save the task: \(error.localizedDescription)"
        }
    }
}
