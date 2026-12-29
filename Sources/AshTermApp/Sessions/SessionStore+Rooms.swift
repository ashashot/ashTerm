import AppKit
import AshCore
import Foundation

/// Who a bulk relaunch started, skipped and failed on, by agent name.
struct RelaunchSummary {
    /// Agents started in new sessions.
    var launched: [String] = []
    /// Agents skipped because the agent or its room is paused.
    var paused: [String] = []
    /// Agents skipped because their session is already alive.
    var running: [String] = []
    /// Agents that could not start, with the reason.
    var failed: [(name: String, reason: String)] = []

    /// One line for the dashboard and the room, next to the buttons.
    var notice: String {
        var parts: [String] = []
        if !launched.isEmpty { parts.append("Launched \(launched.count)") }
        if !paused.isEmpty { parts.append("paused: \(paused.count)") }
        if !running.isEmpty { parts.append("already running: \(running.count)") }
        if let first = failed.first {
            parts.append(failed.count == 1 ? "failed: \(first.name) — \(first.reason)"
                                           : "failed \(failed.count): \(first.name) — \(first.reason)")
        }
        return parts.joined(separator: " · ")
    }
}

/// An agent waiting for the user's answer, as the project dashboard lists it.
struct PendingApproval: Identifiable, Equatable {
    var id: String { sessionID }
    let sessionID: String
    /// The project of the room the agent belongs to; `nil` for a session outside rooms.
    let project: String?
    let directory: String
    let agentID: String?
    let title: String
    let icon: String?
    let room: String?
    /// The line that asks, or the agent's notification text.
    let question: String?
    let since: Date
    /// Set only when a permission menu is on the screen: then Approve and Reject can answer it.
    let keys: ApprovalPrompt.Keys?
}

/// Mail between room agents and the election of room leads. Everything goes through the app,
/// which knows which agent sits in which session and so who may write to whom.
extension SessionStore {
    // MARK: Pause

    func setPaused(_ paused: Bool, agent: RoomAgent, project: String) {
        changeRoster(project) {
            try RoomStore.update(project: project) { roster in
                if let index = roster.agents.firstIndex(where: { $0.id == agent.id }) { roster.agents[index].isPaused = paused }
            }
        }
        applyPause(project)
    }

    /// The room agent running in a session, with its project.
    func roomAgent(of session: TerminalSession) -> (agent: RoomAgent, project: String)? {
        for (project, roster) in rooms {
            if let agent = roster.agents.first(where: { $0.sessionID == session.id }) { return (agent, project) }
        }
        return nil
    }

    /// Resumes a paused session the way it was paused: its room when the whole room is paused,
    /// otherwise the agent alone. A session outside any room is simply woken.
    func resume(_ session: TerminalSession) {
        guard let (agent, project) = roomAgent(of: session) else { return thaw(session) }
        if let room = rooms[project]?.room(of: agent), room.isPaused == true {
            setPaused(false, room: room, project: project)
        }
        setPaused(false, agent: agent, project: project)
    }

    /// Pauses or resumes whole rooms; with no room given, every room of the project.
    func setPaused(_ paused: Bool, room: Room? = nil, project: String) {
        changeRoster(project) {
            try RoomStore.update(project: project) { roster in
                for index in roster.rooms.indices where room == nil || roster.rooms[index].id == room?.id {
                    roster.rooms[index].isPaused = paused
                }
                // "Resume all" also wakes agents paused one by one.
                if !paused, room == nil {
                    for index in roster.agents.indices { roster.agents[index].isPaused = false }
                }
            }
        }
        applyPause(project)
    }

    /// Makes the sessions match the roster.
    private func applyPause(_ project: String) {
        guard let roster = rooms[project] else { return }
        for agent in roster.agents {
            guard let session = session(for: agent) else { continue }
            if roster.isPaused(agent) {
                freeze(session)
            } else {
                thaw(session)
            }
        }
    }

    /// Stops every process of the session, so the agent spends nothing and later carries on
    /// from the same place. The shell is stopped first and woken last: it never sees its
    /// program stop, so it keeps it in the foreground.
    private func freeze(_ session: TerminalSession) {
        guard !session.isFrozen, let shell = session.shellPID else { return }
        session.isFrozen = true
        session.shellIsStopped = kill(shell, SIGSTOP) == 0
        // The flag and the shell change at once, so a resume right after cannot be overtaken.
        Task {
            // A process may start another while the rest are being stopped, so look again.
            for _ in 0..<4 {
                let members = await membersOf(session)
                guard session.isFrozen else { return }
                let new = members.filter { $0.pid != shell && !session.frozenProcesses.contains($0) }
                if new.isEmpty { break }
                for process in new {
                    ProcessSignaler.send(SIGSTOP, to: process)
                    session.frozenProcesses.append(process)
                }
            }
        }
    }

    func thaw(_ session: TerminalSession) {
        guard session.isFrozen else { return }
        for process in session.frozenProcesses.reversed() {
            ProcessSignaler.send(SIGCONT, to: process)
        }
        if session.shellIsStopped, let shell = session.shellPID { kill(shell, SIGCONT) }
        session.frozenProcesses = []
        session.shellIsStopped = false
        session.isFrozen = false
    }

    // MARK: Relaunch

    /// Only Claude Code takes a conversation to resume by its ID.
    func canResume(_ agent: RoomAgent) -> Bool {
        agent.conversationID != nil && AgentCatalog.preset(id: agent.presetID)?.executable == "claude"
    }

    /// Why a closed agent cannot be started again right now, if anything.
    func relaunchProblem(_ agent: RoomAgent, project: String) -> String? {
        let origin = cloudRelaunchOrigin(for: agent, project: project)
        let preset = AgentCatalog.preset(id: origin?.presetID ?? agent.presetID) ?? AgentCatalog.defaultPreset
        return relaunchProblem(agent, project: project, preset: preset, model: origin == nil ? agent.model : origin?.model)
    }

    private func relaunchProblem(_ agent: RoomAgent, project: String, preset: AgentPreset, model: String?) -> String? {
        if rooms[project]?.isPaused(agent) == true { return "The agent or its room is paused: resume it first" }
        if role(id: agent.roleID) == nil { return "The role “\(agent.roleID)” no longer exists" }
        // A local agent with its own recorded model is not blocked by the empty global local
        // model: the “choose a model” gate of preset.problem applies only when the agent has
        // none. The executable check always applies, so preset.problem stays for the rest.
        let hasOwnModel = !(model?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if preset.usesLocalModel, hasOwnModel, AgentCatalog.isInstalled(preset.executable) { return nil }
        return preset.problem
    }

    /// Starts a closed agent again in a new session, with the same role, model and room rules.
    /// The agent keeps its name and mailbox; `resume` carries on with its last conversation.
    @discardableResult
    func relaunch(_ agent: RoomAgent, project: String, resume: Bool = false, task: String? = nil,
                  onFallback: Bool = false, allowFullAccessPrompt: Bool = true) -> TerminalSession? {
        if let running = session(for: agent) { return running }
        // Refused here, so the agent is not attached to the fallback shell of a disconnected project.
        guard !refuseUnavailable(project) else { return nil }
        let origin = onFallback ? nil : cloudRelaunchOrigin(for: agent, project: project)
        let preset = AgentCatalog.preset(id: origin?.presetID ?? agent.presetID) ?? AgentCatalog.defaultPreset
        let model = origin == nil ? agent.model : origin?.model
        if let problem = relaunchProblem(agent, project: project, preset: preset, model: model) {
            roomError = problem
            return nil
        }
        guard let role = role(id: agent.roleID) else { return nil }
        let roster = rooms[project]
        let trimmed = task?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let task: String? = trimmed.isEmpty ? nil : trimmed
        let conversation = resume && preset.executable == "claude" ? agent.conversationID : nil
        // A worktree removed since then: the project folder is the next best place.
        var directory = agent.directory
        var isFolder: ObjCBool = false
        let missing = !FileManager.default.fileExists(atPath: directory, isDirectory: &isFolder) || !isFolder.boolValue
        if missing { directory = project }
        let approval = RoomAgentFullAccess(agentID: agent.id, project: project, directory: directory)
        if preset.usesCodexFullAccess, !approval.isApproved() {
            guard allowFullAccessPrompt else {
                roomError = InterfaceLanguage.current.text("Start this agent manually to approve full access.")
                return nil
            }
            guard confirmFullAccess(for: preset, in: directory) else {
                roomError = InterfaceLanguage.current.text("Full access launch cancelled.")
                return nil
            }
        }
        do {
            let instructions = try RoleLauncher.prepare(project: project, role: role, agentName: agent.name,
                                                          roomName: roster?.room(of: agent)?.name ?? Room.main.name,
                                                          workingDirectory: directory, roles: roles)
            // The model the agent was stopped on, local presets included: the command line
            // honours it for local models too, falling back to the global one when empty.
            let resolved = RoleLauncher.resolve(preset: preset, model: model ?? "", role: role,
                                                // The agent keeps its program: a Codex agent never turns into Claude.
                                                isInstalled: { $0 == preset.executable && canLaunch($0, project: project) })
            var command = resolved.preset.command(prompt: conversation == nil ? task : nil,
                                                  model: resolved.model,
                                                  instructions: instructions,
                                                  arguments: try RoleLauncher.roomArguments(for: resolved.preset, role: role),
                                                  workingDirectory: directory)
            if let conversation {
                command += " --resume " + Shell.quote(conversation)
                if let task { command += " " + Shell.quote(task) }
            }
            guard let session = launch(command: command, in: directory) else { return nil }
            do {
                try RoomStore.update(project: project) { roster in
                    if origin != nil { roster.switchBack(agent.id) }
                    roster.attach(agent.id, to: session.id, keepingConversation: conversation != nil)
                    if let task, let index = roster.agents.firstIndex(where: { $0.id == agent.id }) {
                        roster.agents[index].task = task
                    }
                }
            } catch {
                perform(PendingTermination(session: session, kind: .closeSession))
                throw error
            }
            if resolved.preset.usesCodexFullAccess { approval.approve() }
            recorder.setRoomContext(HistoryRecorder.roomContext(agent: agent, project: project,
                                                                 instructions: instructions.text), for: session.id)
            changeRoster(project) {}
            if missing {
                roomError = "The folder \(Format.abbreviatePath(agent.directory)) is gone: “\(agent.name)” started in the project folder."
            }
            sidebarSelection = session.id
            return session
        } catch {
            roomError = error.localizedDescription
            return nil
        }
    }

    struct LaunchFailure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    /// Adds an agent to a room and starts it in a new session in `directory`.
    /// - Parameter canRun: the programs the role's own model preference may choose from.
    func addAgent(project: String, roomID: String, role: AgentRole, name: String, preset: AgentPreset, model: String = "",
                  prompt: String = "", worktree: Bool = false, directory: String,
                  setupCommand: String? = nil,
                  canRun: (String) -> Bool) throws -> RoomAgent {
        guard !refuseUnavailable(directory) else {
            throw LaunchFailure(roomError ?? "The agent did not start")
        }
        let instructions = try RoleLauncher.prepare(project: project, role: role, agentName: name,
                                                    roomName: rooms[project]?.rooms.first { $0.id == roomID }?.name ?? Room.main.name,
                                                    workingDirectory: directory, roles: roles)
        let resolved = RoleLauncher.resolve(preset: preset, model: model == role.suggestedModel ? "" : model, role: role,
                                            isInstalled: canRun)
        let agentCommand = resolved.preset.command(prompt: prompt, model: resolved.model, instructions: instructions,
                                                   arguments: try RoleLauncher.roomArguments(for: resolved.preset, role: role),
                                                   workingDirectory: directory)
        let command = setupCommand.map { $0 + " && " + agentCommand } ?? agentCommand
        // Save the room membership before the shell can run setup or the agent can ask for work.
        let session = TerminalSession(workingDirectory: directory, initialCommand: command)
        let added = try RoomStore.addAgent(project: project, name: name, roleID: role.id, presetID: resolved.preset.id,
                                           model: resolved.preset.usesLocalModel ? LocalModels.model : (resolved.model.isEmpty ? nil : resolved.model),
                                           worktree: worktree, directory: directory,
                                           sessionID: session.id,
                                           task: prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : prompt,
                                           roomID: roomID)
        openSession(session)
        guard session.isRunning else {
            perform(PendingTermination(session: session, kind: .closeSession))
            try RoomStore.removeAgent(project: project, id: added.id)
            throw LaunchFailure("The agent session did not start.")
        }
        RecentProjects.add(directory)
        // The form already shows the warning next to the selected preset.
        if resolved.preset.usesCodexFullAccess {
            RoomAgentFullAccess(agentID: added.id, project: project, directory: directory).approve()
        }
        changeRoster(project) {}
        recorder.setRoomContext(HistoryRecorder.roomContext(agent: added, project: project,
                                                            instructions: instructions.text), for: session.id)
        return added
    }

    /// `ashterm launch …`: a lead starts agents of its own room within what the user allows.
    private func launchForLead(_ text: String, caller: RoomAgent, project: String, roster: Roster) -> ControlResponse {
        func refuse(_ message: String) -> ControlResponse { ControlResponse(ok: false, message: message) }
        guard roster.isLead(caller) else { return refuse("only the lead of the room may start agents") }
        let room = roster.roomID(of: caller)
        let policy = LeadLaunchPolicy.load(project, room: room)
        guard policy.isEnabled else { return refuse(LeadLaunchPolicy.disabled) }
        guard roster.room(of: caller)?.isPaused != true else { return refuse("the room is paused") }

        let members = roster.agents(in: room)
        // An open session counts even before its agent has started, or a burst would pass the limit.
        let running = members.filter { session(for: $0) != nil }.count
        func program(of agent: RoomAgent) -> String { cloudRelaunchOrigin(for: agent, project: project)?.presetID ?? agent.presetID }
        func isUsable(_ preset: AgentPreset) -> Bool {
            preset.problem == nil && (preset.usesLocalModel || canLaunch(preset.executable, project: project))
        }
        let words = text.split(separator: " ").map(String.init)

        guard let first = words.first else {
            let closed = members.filter { session(for: $0) == nil && !roster.isPaused($0) }
            let allowedRoles = roles.filter { policy.allows(role: $0.id) }
            return ControlResponse(ok: true, message: [
                "Running in your room: \(running) of \(policy.maxRunning).",
                "Programs: " + (policy.allowedPrograms.isEmpty ? "none" : policy.allowedPrograms.joined(separator: ", ")),
                "Roles: " + (allowedRoles.isEmpty ? "none" : allowedRoles.map { "\($0.id) (\($0.title))" }.joined(separator: ", ")),
                "Closed agents: " + (closed.isEmpty ? "none" : closed.map { "\($0.name) (\($0.roleID), \(program(of: $0)))" }.joined(separator: ", ")),
                "Start a closed agent: ashterm launch NAME. Add one: ashterm launch --new ROLE [PROGRAM].",
            ].joined(separator: "\n"))
        }

        // The user keeps working where they are, and a refusal goes to the lead, not to the dashboard.
        let selection = selectedID, savedError = roomError
        defer {
            selectedID = selection
            roomError = savedError
        }
        roomError = nil
        let started: String
        if first == "--new" {
            guard (2...3).contains(words.count) else { return refuse("usage: ashterm launch --new ROLE [PROGRAM]") }
            guard let role = roles.first(where: { $0.id.lowercased() == words[1].lowercased() }) else {
                return refuse("there is no role \(words[1]); roles: ashterm launch")
            }
            let asked = words.count == 3 ? words[2].lowercased() : nil
            if let problem = policy.refusal(program: asked, role: role.id, running: running) { return refuse(problem) }
            let usable = (asked.map { [$0] } ?? policy.allowedPrograms).compactMap(AgentCatalog.preset).filter(isUsable)
            guard let preset = usable.first else {
                return refuse("no allowed program can start now: not installed, without quota or without a local model")
            }
            let programs = Set(usable.filter { !$0.usesLocalModel }.map(\.executable))
            do {
                started = try addAgent(project: project, roomID: room, role: role,
                                       name: RoomStore.uniqueName(project: project, base: RoomStore.sanitize(role.id)),
                                       preset: preset, directory: project, canRun: programs.contains).name
            } catch {
                return refuse(error.localizedDescription)
            }
        } else {
            guard words.count == 1, let agent = members.first(where: { $0.name == RoomStore.sanitize(first) }) else {
                return refuse("no agent “\(text)” in your room")
            }
            guard session(for: agent) == nil else { return refuse("“\(agent.name)” already has an open session") }
            let id = program(of: agent)
            if let problem = policy.refusal(program: id, role: agent.roleID, running: running) { return refuse(problem) }
            if let preset = AgentCatalog.preset(id: id), !preset.usesLocalModel, !canLaunch(preset.executable, project: project) {
                return refuse("\(id) is not installed or its quota is used up")
            }
            guard relaunch(agent, project: project, allowFullAccessPrompt: false) != nil else {
                return refuse(roomError ?? "the agent did not start")
            }
            started = agent.name
        }
        relaunchNotice = InterfaceLanguage.current.text("\(caller.name) launched \(started)")
        return ControlResponse(ok: true, message: "Started: \(started). Running: \(running + 1) of \(policy.maxRunning). "
            + "Give it work: ashterm tasks ID assign \(started), or ashterm msg \(started) \"TEXT\".")
    }

    /// Starts every closed, unpaused agent of the project (or of one room) again, each on
    /// its own role and model. Paused and live agents are never touched; one failure does
    /// not abort the rest. The selection and `roomError` are left as they were — the result
    /// reaches the user as `relaunchNotice`, a line next to the buttons, not an error.
    @discardableResult
    func relaunchAll(in project: String, room: Room? = nil) -> RelaunchSummary {
        guard let roster = rooms[project] else { return RelaunchSummary() }
        let targets = roster.relaunchTargets(in: room?.id, liveSessionIDs: Set(sessions.map(\.id)))
        var summary = RelaunchSummary(paused: targets.paused.map(\.name),
                                      running: targets.running.map(\.name))
        let previous = selectedID
        let savedError = roomError
        for agent in targets.launch {
            if relaunch(agent, project: project) != nil {
                summary.launched.append(agent.name)
            } else {
                summary.failed.append((agent.name, roomError ?? "The agent did not start"))
            }
        }
        selectedID = previous
        roomError = savedError
        let notice = summary.notice
        relaunchNotice = notice.isEmpty ? nil : notice
        return summary
    }

    /// Agents of the project (or of one room) whose session is closed and can be started again.
    func closedAgents(_ project: String, room: Room? = nil) -> [RoomAgent] {
        guard let roster = rooms[project] else { return [] }
        let agents = room.map { roster.agents(in: $0.id) } ?? roster.agents
        return agents.filter { session(for: $0) == nil && relaunchProblem($0, project: project) == nil }
    }

    /// Notes the conversation each Claude agent is in, so it can be resumed after its session closes.
    func rememberConversations() {
        for (project, roster) in rooms {
            for agent in roster.agents where AgentCatalog.preset(id: agent.presetID)?.executable == "claude" {
                guard let id = session(for: agent)?.summary.agentInfos.first?.agentSessionID,
                      id != agent.conversationID
                else { continue }
                var changed = false
                try? RoomStore.update(project: project) { changed = $0.remember(conversation: id, of: agent.id) }
                if changed { rooms[project] = RoomStore.load(project: project) }
            }
        }
    }

    // MARK: Leads

    func appoint(_ agent: RoomAgent, project: String) {
        changeRoster(project) { try RoomStore.update(project: project) { $0.appoint(agent) } }
        tell(agent, "You were appointed the lead of the room. Details: ashterm team")
    }

    func tellLead(of roomID: String, project: String, _ note: String) {
        if let lead = rooms[project]?.lead(of: roomID) { tell(lead, note) }
    }

    /// Starts elections where a room has lost its lead, and finishes the ones ready to be counted.
    func arrangeLeads(_ project: String) {
        guard let roster = rooms[project] else { return }
        for room in roster.rooms where roster.needsElection(in: room.id) {
            startElection(in: room.id, project: project)
        }
        settleElections(project)
    }

    func startElection(in roomID: String, project: String) {
        guard let roster = rooms[project] else { return }
        let voters = roster.agents(in: roomID).filter(canVote)
        // With nobody to vote, the election would never end.
        guard voters.count > 1 else { return }
        do {
            try RoomStore.update(project: project) { $0.startElection(in: roomID) }
            rooms[project] = RoomStore.load(project: project)
        } catch {
            roomError = error.localizedDescription
            return
        }
        for agent in voters {
            tell(agent, "An election of the room lead is running. Look at the team: ashterm team, then vote: ashterm vote <name>.")
        }
    }

    private func canVote(_ agent: RoomAgent) -> Bool {
        guard let session = session(for: agent), !session.isFrozen else { return false }
        // A session whose agent has quit stays open; a fresh one has not started the agent yet.
        return !session.summary.jobs.isEmpty || Date().timeIntervalSince(session.startedAt) < 60
    }

    func settleElections(_ project: String) {
        guard var roster = rooms[project] else { return }
        for room in roster.rooms where room.isElecting == true {
            let voters = Set(roster.agents(in: room.id).filter(canVote).map(\.id))
            guard let lead = roster.settleElection(in: room.id, voters: voters) else { continue }
            do {
                try RoomStore.update(project: project) { $0.appoint(lead) }
                rooms[project] = RoomStore.load(project: project)
                tell(lead, "The team chose you to lead the room “\(room.name)”. Details: ashterm team")
            } catch {
                roomError = error.localizedDescription
            }
        }
    }

    // MARK: Project tasks

    func projectTasks(_ project: String) throws -> [ProjectTask] {
        let roster = rooms[project] ?? Roster()
        return try ProjectTaskStore.load(project: project).map { $0.normalized(in: roster) }
    }

    private func taskProviderCapacity(_ project: String) -> [String: ProjectTaskCommand.ProviderCapacity] {
        let now = Date()
        let gemini = SidebarQuota.gemini(in: sessions)
        let weights = Dictionary(uniqueKeysWithValues: TaskQuotaProvider.allCases.map { provider in
            let quota = provider == .gemini ? gemini : taskQuotaReadings[provider]?.current(at: now)
            let remaining = quota?.windows.map(\.remaining).min() ?? 100
            let configured = UserDefaults.standard.integer(forKey: provider.weightKey(project))
            return (provider, Double(max(1, configured)) * remaining / 100)
        })
        return AgentCatalog.presets.reduce(into: [:]) { result, preset in
            guard let provider = TaskQuotaProvider(preset: preset), let weight = weights[provider] else { return }
            result[preset.id] = .init(provider: provider.rawValue, weight: weight)
        }
    }

    /// Whether a role may start on this program now: it is installed and its account has quota left.
    func canLaunch(_ executable: String, project: String) -> Bool {
        guard AgentCatalog.isInstalled(executable) else { return false }
        let preset = AgentCatalog.presets.first { $0.executable == executable && !$0.usesLocalModel }
        return preset.flatMap { taskProviderCapacity(project)[$0.id]?.weight }.map { $0 > 0 } ?? true
    }

    /// Agents whose program runs now, busy or not: the ones that may get a new task.
    func runningAgents(_ roster: Roster) -> Set<String> {
        Set(roster.agents.filter {
            switch activity(of: $0) {
            case .working, .waitingForTask, .needsAttention: true
            case .paused, .idle, .closed: false
            }
        }.map(\.id))
    }

    func saveProjectTask(_ task: ProjectTask, project: String, creating: Bool) throws {
        let roster = rooms[project] ?? Roster()
        // Remember existing tasks before the first edit so it can be reported to the leads.
        if taskDeliveries[project] == nil {
            refreshTaskDelivery(project, roster: roster)
        }
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: creating,
                                  capacity: taskProviderCapacity(project), active: runningAgents(roster), roles: roles)
        refreshTaskDelivery(project, roster: roster)
    }

    func refreshTaskDelivery(_ project: String, roster: Roster) {
        do {
            let tasks = try ProjectTaskStore.load(project: project)
            taskBudgetTrees[project] = TaskBudgetTree(tasks: tasks)
            meteredTasks[project] = tasks.reduce(into: [String: [String]]()) { result, task in
                if task.status == .inProgress, let id = task.normalized(in: roster).agentID {
                    result[id, default: []].append(task.id)
                }
            }
            taskDeliveries[project, default: ProjectTaskDelivery()].update(tasks, roster: roster)
            // The history binding of a live room agent follows the tasks it works on.
            for agent in roster.agents where agent.sessionID != nil {
                recorder.refreshRoomContext(agent: agent, tasks: tasks)
            }
            notifyTransitions(taskTransitions[project, default: TaskTransitions()].updateChanges(tasks), project: project)
        } catch {
            taskDeliveries[project] = nil
            taskBudgetTrees[project] = nil
            meteredTasks[project] = nil
            roomError = "Cannot load project tasks: " + error.localizedDescription
        }
        taskRevision += 1
    }

    private func notifyTransitions(_ changes: [TaskTransitions.Change], project: String) {
        let name = URL(fileURLWithPath: project).lastPathComponent
        let language = InterfaceLanguage.current
        for change in changes {
            guard let category = change.category else { continue }
            let task = change.task
            let title: String
            switch task.status {
            case .blocked: title = language.text("Task blocked · \(name)")
            case .done: title = language.text("Task completed · \(name)")
            case .todo, .inProgress: title = "\(task.status.localizedLabel) · \(name)"
            }
            let body = String(task.title.prefix(200))
            let target = NotificationTarget.task(task.id, project: project)
            notifyRemote(category, title: title, body: body, target: target)
            Notifier.shared.post(category, title: title, body: body, target: target)
        }
    }

    // MARK: Mail

    /// Queues a line for the agent; it is typed into its session once the agent waits for input.
    func tell(_ agent: RoomAgent, _ text: String) {
        var notes = pendingNotes[agent.id] ?? []
        if !notes.contains(text) { notes.append(text) }
        pendingNotes[agent.id] = notes
    }

    /// After a restart the queue of notes is gone, but letters may still wait unread. Queues one
    /// note for each agent that has unread mail the first time this run sees it; the agent's own
    /// `ashterm inbox` marks the mail read, so old read letters never come back, and later
    /// changes of the roster never repeat the note.
    func restoreUnreadMail(_ project: String, roster: Roster) {
        for agent in roster.agents {
            guard MailBook.shared.ledger.shouldRestore(agentID: agent.id, read: agent.inboxRead,
                                                       length: RoomStore.readInbox(project: project, agent: agent.name)?.count),
                  !(pendingNotes[agent.id] ?? []).contains(where: { $0.hasPrefix(Self.mailNote) }) else { continue }
            notifyMail(agent, project: project, note: "\(Self.mailNote): read it with ashterm inbox.")
        }
    }

    /// Notes when the letters an agent just read were sent, so the chat can show how long they waited.
    private func recordRead(of caller: RoomAgent, project: String, previousMark: Int) {
        guard let mark = rooms[project]?.agents.first(where: { $0.id == caller.id })?.inboxRead,
              mark != previousMark else { return }
        let items = RoomStore.chat(project: project).flatMap { message in
            message.to.filter { $0.agentID == caller.id }.map {
                MailLatency.Item(key: MailLatency.key(message: message.id, agent: caller.id),
                                 mailboxEnd: $0.mailboxEnd, sent: message.date)
            }
        }
        let now = Date()
        let keys = MailLatency.newlyRead(items, previousMark: previousMark, mark: mark, logged: [])
        MailBook.shared.record(keys, at: now)
    }

    /// Try the recipient immediately. The monitor retries when a busy or paused agent returns.
    private func notifyMail(_ agent: RoomAgent, project: String, note: String) {
        tell(agent, note)
        guard let roster = rooms[project],
              let current = roster.agents.first(where: { $0.id == agent.id }),
              current.sessionID == agent.sessionID else { return }
        deliverNotes(to: current, project: project, roster: roster)
    }

    func deliverNotes() {
        for (project, roster) in rooms {
            if roster.rooms.contains(where: { $0.isElecting == true }) { settleElections(project) }
            for agent in roster.agents {
                deliverNotes(to: agent, project: project, roster: roster)
            }
        }
    }

    private func deliverNotes(to agent: RoomAgent, project: String, roster: Roster) {
        guard pendingNotes[agent.id] != nil || taskDeliveries[project]?.hasPending(for: agent) == true,
              !roster.isPaused(agent), let session = session(for: agent), session.canReceiveNotice,
              isReadyForInput(agent, in: session) else { return }
        var notes = pendingNotes.removeValue(forKey: agent.id) ?? []
        if let notice = taskDeliveries[project]?.takeNotice(for: agent) {
            notes.append(notice)
        }
        guard !notes.isEmpty else { return }
        session.submit(notes.joined(separator: " "))
    }

    // MARK: Chat

    func reloadChat(_ project: String) {
        chats[project] = RoomStore.chat(project: project)
    }

    /// The user's letter to one agent, a room or everybody; it reaches each agent like other mail.
    func sendFromUser(_ text: String, to agents: [RoomAgent], project: String) {
        do {
            try RoomStore.send(project: project, from: nil, to: agents, text: text)
            reloadChat(project)
            for agent in agents {
                notifyMail(agent, project: project, note: "\(Self.mailNote) from the user: read it with ashterm inbox and answer with ashterm msg user \"<answer>\".")
            }
            roomError = nil
        } catch {
            roomError = error.localizedDescription
        }
    }

    private func notifyReply(from agent: RoomAgent, project: String, text: String) {
        let title = "\(role(id: agent.roleID)?.title ?? agent.name) · \(URL(fileURLWithPath: project).lastPathComponent)"
        let body = String(text.prefix(200))
        notifyRemote(.agentMessage, title: title, body: body, target: .chat(project))
        guard !NSApp.isActive || selectedID != project else { return }
        Notifier.shared.post(.agentMessage, title: title, body: body, target: .chat(project))
    }

    /// An idle agent may be flagged as needing attention only because it rang the bell when it
    /// finished; a permission prompt reports another status, so typing is safe when it is idle.
    private func isReadyForInput(_ agent: RoomAgent, in session: TerminalSession) -> Bool {
        switch activity(of: agent) {
        case .waitingForTask: true
        case .needsAttention: session.summary.agentInfos.contains(where: \.isIdle) || session.guessedActivity == .waitingForInput
        default: false
        }
    }

    // MARK: Local fallback

    /// Moves agents whose paid limits ran out to a local model, in projects that allow it.
    /// Two triggers: the subscription window reported by Claude Code's status line, and a
    /// quota error at the bottom of the agent's screen. Only an agent that is not mid-turn
    /// is switched, so no work in flight is cut.
    func checkFallbacks() {
        let now = Date()
        guard now.timeIntervalSince(lastFallbackCheck) >= 5 else { return }
        lastFallbackCheck = now
        let limits = UsageLimits.load()
        for (project, roster) in rooms where ProjectState.load(project: project).fallsBackToLocalModel {
            for agent in roster.agents where agent.fallback == nil && !roster.isPaused(agent) {
                if let back = switchedBackAt[agent.id], now.timeIntervalSince(back) < 3600 { continue }
                guard let local = AgentCatalog.localFallback(for: agent.presetID),
                      let session = session(for: agent), !session.isFrozen,
                      activity(of: agent) != .working
                else { continue }
                let onSubscription = session.summary.agentInfos.contains { $0.billing == .subscription }
                let reason: String
                if onSubscription, let limits, limits.isExhausted(at: now) {
                    reason = limits.reachedWindow == .sevenDay ? "the 7-day subscription limit ran out"
                                                               : "the 5-hour subscription limit ran out"
                } else if UsageLimits.reportsQuotaError(onScreen: session.terminalView.screenText) {
                    reason = "the agent reported a quota error"
                } else {
                    continue
                }
                fallBack(agent, to: local, project: project, reason: reason)
            }
        }
    }

    /// Restarts the agent on the local preset, resuming its Claude conversation when it can,
    /// and announces the switch to the agent and to the user.
    func fallBack(_ agent: RoomAgent, to local: AgentPreset, project: String, reason: String) {
        let model = LocalModels.model
        let name = role(id: agent.roleID)?.title ?? agent.name
        guard !model.isEmpty else {
            if fallbackWarned.insert(agent.id).inserted {
                relaunchNotice = "\(name): \(reason), but no local model is chosen — set one in Settings → Agents."
                postFallback(title: "\(name) cannot fall back", body: "Choose a local model in Settings → Agents.",
                             agent: agent, project: project)
            }
            return
        }
        let resumes = local.executable == "claude" && canResume(agent)
        // Checked before the running session is ended: nothing could take its place.
        guard !refuseUnavailable(project) else { return }
        endSession(of: agent)
        changeRoster(project) {
            try RoomStore.update(project: project) { $0.fallBack(agent.id, toPreset: local.id, model: model, reason: reason) }
        }
        guard let moved = rooms[project]?.agents.first(where: { $0.id == agent.id }) else { return }
        let shown = selectedID
        guard let session = relaunch(moved, project: project, resume: resumes, onFallback: true) else {
            notifyFailure(of: moved, project: project, reason: roomError ?? "The local model session did not start.")
            return
        }
        selectedID = shown
        var note = "Your paid model is unavailable: \(reason). ashTerm moved you to the local model \(model)"
        note += resumes ? " and resumed this conversation. Carry on." : "."
        if !resumes, let task = agent.task { note += " Your task: \(task)" }
        tell(moved, note)
        relaunchNotice = "\(name) switched to the local model \(model): \(reason)."
        postFallback(title: "\(name) switched to a local model", body: "\(model) — \(reason)",
                     agent: moved, project: project, sessionID: session.id)
    }

    /// Puts an agent back on the model it had before the fallback, carrying the conversation.
    func switchBack(_ agent: RoomAgent, project: String) {
        guard let origin = agent.fallback, !refuseUnavailable(project) else { return }
        let resumes = canResume(agent) && AgentCatalog.preset(id: origin.presetID)?.executable == "claude"
        endSession(of: agent)
        changeRoster(project) { try RoomStore.update(project: project) { $0.switchBack(agent.id) } }
        fallbackWarned.remove(agent.id)
        switchedBackAt[agent.id] = Date()
        guard let restored = rooms[project]?.agents.first(where: { $0.id == agent.id }) else { return }
        let shown = selectedID
        if relaunch(restored, project: project, resume: resumes) != nil {
            selectedID = shown
            let model = origin.model ?? AgentCatalog.preset(id: origin.presetID)?.toolName ?? origin.presetID
            tell(restored, "You are back on \(model)." + (resumes ? " Carry on." : ""))
            relaunchNotice = "\(role(id: agent.roleID)?.title ?? agent.name) is back on \(model)."
        }
    }

    /// A fallback lasts until the agent is started again: by then its account may have quota,
    /// and if not, the next quota error moves it back to the local model.
    private func cloudRelaunchOrigin(for agent: RoomAgent, project: String) -> RoomAgent.FallbackOrigin? {
        guard let origin = agent.fallback, let preset = AgentCatalog.preset(id: origin.presetID),
              canLaunch(preset.executable, project: project),
              preset.executable != "claude" || UsageLimits.load()?.isExhausted() != true
        else { return nil }
        return origin
    }

    /// Restarts an agent recorded on a local model on its program's own models. For one that
    /// was moved there by a limit, `switchBack` restores the exact model instead.
    func runOnCloud(_ agent: RoomAgent, project: String) {
        guard agent.fallback == nil, let cloud = AgentCatalog.cloudCounterpart(of: agent.presetID),
              !refuseUnavailable(project) else { return }
        endSession(of: agent)
        changeRoster(project) { try RoomStore.update(project: project) { $0.move(agent.id, toPreset: cloud.id) } }
        guard let moved = rooms[project]?.agents.first(where: { $0.id == agent.id }), !(rooms[project]?.isPaused(moved) ?? false)
        else { return }
        let shown = selectedID
        if relaunch(moved, project: project) != nil {
            selectedID = shown
            relaunchNotice = "\(agent.name) now runs on \(cloud.toolName)."
        }
    }

    /// Room agents of the project running on a local model because their limits ran out.
    func fallenBack(_ project: String) -> [RoomAgent] {
        rooms[project]?.agents.filter { $0.fallback != nil } ?? []
    }

    private func postFallback(title: String, body: String, agent: RoomAgent, project: String, sessionID: String? = nil) {
        let projectName = URL(fileURLWithPath: project).lastPathComponent
        Notifier.shared.post(.usageLimit, title: "\(title) · \(projectName)", body: body,
                             target: sessionID.map { .session($0) } ?? .project(project))
    }

    // MARK: Approvals

    /// Finds every session that waits for the user. A permission menu on the screen can be
    /// answered from the dashboard; an attention without a recognised menu can only be opened.
    func refreshApprovals() {
        var found: [PendingApproval] = []
        let now = Date()
        for session in sessions where session.isRunning && !session.isFrozen && !session.summary.jobs.isEmpty {
            let prompt = ApprovalPrompt.find(in: session.terminalView.screenText)
            // A bell at the agent's own prompt only says it finished its turn: that is not a question.
            let finishedTurn = session.summary.agentInfos.contains(where: \.isIdle)
            let asks = session.status == .needsAttention && !finishedTurn
            guard prompt != nil || asks else { continue }
            let since = waitingSince[session.id] ?? now
            waitingSince[session.id] = since
            let owner = roomAgent(in: session)
            let executable = owner.flatMap { AgentCatalog.preset(id: $0.1.presetID)?.executable }
                ?? Self.executable(ofTool: session.summary.agents.first?.label)
            let label = label(for: session)
            found.append(PendingApproval(
                sessionID: session.id,
                project: owner?.0,
                directory: session.summary.workingDirectory ?? session.workingDirectory,
                agentID: owner?.1.id,
                title: label.title,
                icon: label.icon,
                room: owner.flatMap { rooms[$0.0]?.room(of: $0.1)?.name },
                question: prompt?.question ?? session.attention?.message,
                since: since,
                keys: prompt.map { _ in ApprovalPrompt.keys(forExecutable: executable) }
            ))
        }
        let waiting = Set(found.map(\.sessionID))
        attentionLedger.keep(waiting, at: now)
        for approval in found where attentionLedger.announce(approval.sessionID, at: now) {
            let title = InterfaceLanguage.current.text("\(approval.title) is waiting for you")
            recordRemoteAttention(title: title, sessionID: approval.sessionID)
            // Already on screen: the user sees the session or its project.
            if NSApp.isActive, selectedID == approval.sessionID || (approval.project != nil && selectedID == approval.project) { continue }
            Notifier.shared.post(.attention, title: title,
                                 // A menu read off the screen may hold code or secrets: keep it off the lock screen.
                                 body: (approval.keys == nil ? approval.question : nil) ?? InterfaceLanguage.current.text("Your answer or confirmation is needed."),
                                 target: .session(approval.sessionID))
        }
        waitingSince = waitingSince.filter { waiting.contains($0.key) }
        found.sort { $0.since < $1.since }
        if found != approvals { approvals = found }
    }

    /// The approvals of one project: its room agents and anything running in its folder.
    func approvals(in project: String) -> [PendingApproval] {
        approvals.filter { $0.project == project || $0.directory == project || $0.directory.hasPrefix(project + "/") }
    }

    /// Answers the agent's permission menu with its own keys; the session clears its
    /// attention as if the user had typed.
    func answer(_ approval: PendingApproval, approve: Bool) {
        guard let keys = approval.keys, let session = sessions.first(where: { $0.id == approval.sessionID }) else { return }
        session.press(approve ? keys.approve : keys.reject)
        approvals.removeAll { $0.sessionID == approval.sessionID }
        waitingSince[approval.sessionID] = nil
        attentionLedger.answer(approval.sessionID, at: Date())
    }

    private static func executable(ofTool label: String?) -> String? {
        switch label {
        case "Codex": "codex"
        case "Gemini CLI": "gemini"
        case "Antigravity CLI": "agy"
        case "Claude Code": "claude"
        default: nil
        }
    }

    // MARK: Requests from agents

    func handleRoom(_ request: ControlRequest) -> ControlResponse {
        func refuse(_ message: String) -> ControlResponse { ControlResponse(ok: false, message: message) }
        let found = rooms.lazy.compactMap { project, roster in
            roster.agents.first { $0.sessionID == request.sessionID }.map { (project, $0.id) }
        }.first
        guard let (project, agentID) = found, let roster = RoomStore.load(project: project),
              let caller = roster.agents.first(where: { $0.id == agentID })
        else { return refuse("this session is not a room agent") }

        func agent(named name: String?) -> RoomAgent? {
            roster.agents.first { $0.name == RoomStore.sanitize(name ?? "") }
        }

        do {
            switch request.command {
            case .tasks:
                guard caller.sessionID == request.sessionID else { return refuse("session has changed") }
                let result = try ProjectTaskCommand.run(text: request.text, project: project,
                                                        roster: roster, caller: caller,
                                                        capacity: taskProviderCapacity(project), active: runningAgents(roster), roles: roles)
                if result.changed { refreshTaskDelivery(project, roster: roster) }
                return ControlResponse(ok: true, message: result.message)
            case .team:
                return ControlResponse(ok: true, message: team(roster, caller: caller, project: project))
            case .rooms:
                return ControlResponse(ok: true, message: roomsList(caller: caller, project: project, roster: roster))
            case .inbox:
                let mail = try RoomStore.unread(project: project, agent: caller, all: request.text == "--all")
                if let notes = pendingNotes[caller.id] {
                    let remaining = notes.filter { !$0.hasPrefix(Self.mailNote) }
                    pendingNotes[caller.id] = remaining.isEmpty ? nil : remaining
                }
                rooms[project] = RoomStore.load(project: project)
                recordRead(of: caller, project: project, previousMark: caller.inboxRead ?? 0)
                return ControlResponse(ok: true, message: mail.isEmpty ? "No new mail." : mail)
            case .msg:
                let title = role(id: caller.roleID)?.title
                if RoomStore.sanitize(request.target ?? "") == ChatMessage.userName {
                    try RoomStore.send(project: project, from: caller, fromTitle: title, to: [], text: request.text)
                    reloadChat(project)
                    notifyReply(from: caller, project: project, text: request.text)
                    return ControlResponse(ok: true, message: "Sent to the user.")
                }
                if let target = request.target, target.contains("/") {
                    return crossProject(target: target, text: request.text, caller: caller, project: project,
                                        roster: roster, title: title)
                }
                guard let recipient = agent(named: request.target) else { return refuse("no agent “\(request.target ?? "")”") }
                guard roster.canSend(from: caller, to: recipient) else {
                    return refuse("“\(recipient.name)” is in another room: only a lead writes to a lead across rooms")
                }
                try RoomStore.send(project: project, from: caller, fromTitle: title, to: [recipient], text: request.text)
                reloadChat(project)
                notifyMail(recipient, project: project, note: "\(Self.mailNote) from \(caller.name): read it with ashterm inbox.")
                return ControlResponse(ok: true, message: "Sent: \(recipient.name).")
            case .vote:
                guard roster.room(of: caller)?.isElecting == true else { return refuse("no election is running") }
                guard let candidate = agent(named: request.target),
                      roster.roomID(of: candidate) == roster.roomID(of: caller)
                else { return refuse("you can only vote for an agent of your room") }
                try RoomStore.update(project: project) { $0.vote(by: caller.id, for: candidate.id) }
                rooms[project] = RoomStore.load(project: project)
                settleElections(project)
                return ControlResponse(ok: true, message: "Vote accepted: \(candidate.name).")
            case .status:
                let lead = roster.lead(of: roster.roomID(of: caller))
                guard lead == nil || lead?.id == caller.id else { return refuse("the lead writes the project status: \(lead?.name ?? "")") }
                var state = ProjectState.load(project: project)
                state.note = .init(text: String(request.text.prefix(500)), author: caller.name)
                try state.save(project: project)
                return ControlResponse(ok: true, message: "Project status updated.")
            case .memory:
                guard let target = request.target else {
                    let memory = ProjectMemory.context(project: project)
                    return ControlResponse(ok: true, message: memory.isEmpty ? "The user has not shared any project memory yet." : memory)
                }
                guard let kind = ProjectMemory.Kind(rawValue: target.lowercased()) else {
                    return refuse("unknown kind “\(target)”: use decision, requirement, problem or result")
                }
                guard request.text.count <= ProjectMemory.maxEntryLength else {
                    return refuse("the entry is longer than \(ProjectMemory.maxEntryLength) characters")
                }
                try ProjectMemory.add(project: project, kind: kind, text: request.text, author: caller.name)
                return ControlResponse(ok: true, message: "Suggested. Agents see it once the user shares it in the project's Memory.")
            case .pause, .resume:
                guard caller.sessionID == request.sessionID else { return refuse("session has changed") }
                let policy = LeadLaunchPolicy.load(project, room: roster.roomID(of: caller))
                let target = try policy.pauseTarget(named: request.text, caller: caller, roster: roster)
                let pause = request.command == .pause
                setPaused(pause, agent: target, project: project)
                if let error = roomError { return refuse(error) }
                let state = pause ? "paused" : "resumed"
                let hint = !pause && session(for: target) == nil ? ". Session closed. Start with ashterm launch \(target.name)" : ""
                return ControlResponse(ok: true, message: "\(target.name) \(state)\(hint)")
            case .launch:
                return launchForLead(request.text, caller: caller, project: project, roster: roster)
            case .notify, .name, .run:
                return refuse("unknown command")
            }
        } catch {
            return refuse(error.localizedDescription)
        }
    }

    private static let mailNote = "You have mail"

    private func team(_ roster: Roster, caller: RoomAgent, project: String) -> String {
        let own = roster.roomID(of: caller)
        func line(_ agent: RoomAgent) -> String {
            var parts = [role(id: agent.roleID)?.title ?? agent.roleID]
            if roster.isLead(agent) { parts.append("lead") }
            if roster.isPaused(agent) { parts.append("paused") }
            if agent.id == caller.id { parts.append("this is you") }
            return "- \(agent.name) — \(parts.joined(separator: ", "))"
        }
        var lines = ["Your room “\(roster.room(of: caller)?.name ?? "")”:"]
        lines += roster.agents(in: own).map(line)
        if roster.room(of: caller)?.isElecting == true {
            lines.append("An election of the lead is running: ashterm vote <name>.")
        }
        let others = roster.rooms.filter { $0.id != own }.compactMap { room in
            roster.lead(of: room.id).map { "- \($0.name) — lead of the room “\(room.name)”" }
        }
        if roster.isLead(caller) {
            if !others.isEmpty {
                lines.append("As a lead you may also write to:")
                lines += others
            }
            let policy = LeadLaunchPolicy.load(project, room: own)
            if policy.canPauseAgents == true {
                lines.append("Manage your room: ashterm pause NAME or ashterm resume NAME.")
            }
            if policy.isEnabled {
                lines.append("The user lets you start agents in this room: ashterm launch.")
            }
            lines.append("Rooms of other projects: ashterm rooms; a lead writes to a lead with ashterm msg <project>/<agent>.")
        }
        let memory = ProjectMemory.context(project: project)
        if !memory.isEmpty { lines.append(memory) }
        return lines.joined(separator: "\n")
    }

    // MARK: Cross-project rooms

    /// The folder the projects are scanned from, the same one the sidebar uses.
    private var projectsRoot: URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: Preferences.projectsDirectory) ?? NSHomeDirectory())
    }

    /// Every room of every project with its lead; the caller's own room is marked.
    private func roomsList(caller: RoomAgent, project: String, roster: Roster) -> String {
        let own = roster.roomID(of: caller)
        var lines = ["Rooms:"]
        for entry in RoomDirectory.entries(root: projectsRoot) {
            var line = "- \(entry.projectName) · \(entry.roomName) — "
            if let lead = entry.lead {
                line += "lead: \(lead.name)"
                if let title = role(id: lead.roleID)?.title, title != lead.roleID {
                    line += " (\(title))"
                }
                if lead.paused { line += ", paused" }
            } else {
                line += "no lead"
            }
            line += " · \(entry.agentCount) agents"
            if entry.projectPath == project, entry.roomID == own {
                line += " · this is you"
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// A letter from a lead of this project to a lead of another, addressed <project>/<agent>.
    private func crossProject(target: String, text: String, caller: RoomAgent, project: String,
                              roster: Roster, title: String?) -> ControlResponse {
        func refuse(_ message: String) -> ControlResponse { ControlResponse(ok: false, message: message) }
        let parts = target.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            return refuse("write as <project>/<agent>: the project's folder name and the agent's name")
        }
        guard roster.isLead(caller) else {
            return refuse("only a lead writes across projects")
        }
        // One entry per room, so a project with several rooms appears several times: keep one per project.
        var matches: [String: String] = [:]
        for entry in RoomDirectory.entries(root: projectsRoot) where entry.projectName == parts[0] {
            matches[entry.projectPath] = entry.projectName
        }
        guard !matches.isEmpty else { return refuse("no project “\(parts[0])”") }
        guard matches.count == 1 else {
            let candidates = matches.keys.map { Format.abbreviatePath($0) }.sorted().joined(separator: ", ")
            return refuse("several projects named “\(parts[0])”: \(candidates)")
        }
        guard let destination = matches.keys.first, destination != project else {
            return refuse("“\(parts[0])” is this project: write with ashterm msg \(RoomStore.sanitize(parts[1]))")
        }
        guard let targetRoster = RoomStore.load(project: destination),
              let recipient = targetRoster.agents.first(where: { $0.name == RoomStore.sanitize(parts[1]) })
        else { return refuse("no agent “\(parts[1])” in “\(parts[0])”") }
        guard targetRoster.isLead(recipient) else {
            return refuse("“\(recipient.name)” does not lead “\(parts[0])”: only a lead writes to a lead")
        }
        do {
            let sender = "\(URL(fileURLWithPath: project).lastPathComponent):\(caller.name)"
            try RoomStore.sendCrossProject(project: destination, from: sender, fromTitle: title,
                                           to: recipient, text: text)
            reloadChat(destination)
            notifyMail(recipient, project: destination, note: "\(Self.mailNote) from \(sender): read it with ashterm inbox.")
            return ControlResponse(ok: true, message: "Sent: \(sender).")
        } catch {
            return refuse(error.localizedDescription)
        }
    }
}

/// How a session is named in lists: who works there and on which project.
struct SessionLabel: Equatable {
    /// "Developer · my-app" for a room agent, "Claude Code · my-app" for another agent,
    /// the folder name for a plain shell.
    let title: String
    /// The program and model, then the task or what the role is for. `nil` for a plain shell.
    let detail: String?
    let icon: String?
}

extension SessionStore {
    func label(for session: TerminalSession) -> SessionLabel {
        if let (project, agent) = roomAgent(in: session) {
            let role = role(id: agent.roleID)
            let projectName = session.customName ?? URL(fileURLWithPath: project).lastPathComponent
            let tool = AgentCatalog.preset(id: agent.presetID)?.toolName ?? agent.presetID
            let model = agent.model ?? session.summary.agentInfos.first?.model
            let purpose = [agent.task, role?.summary].lazy.compactMap(\.self).first { !$0.isEmpty }
            return SessionLabel(
                title: "\(role?.title ?? agent.roleID) · \(projectName)",
                detail: [[tool, model].compactMap(\.self).joined(separator: " · "), purpose].compactMap(\.self)
                    .joined(separator: " — "),
                icon: role?.icon
            )
        }
        if let agent = session.summary.agents.first {
            return SessionLabel(title: "\(agent.title) · \(session.displayName)",
                                detail: session.summary.agentInfos.first.flatMap { $0.name ?? $0.model }, icon: nil)
        }
        return SessionLabel(title: session.displayName, detail: nil, icon: nil)
    }

    /// The room agent living in the session, with the project of its room.
    private func roomAgent(in session: TerminalSession) -> (String, RoomAgent)? {
        for (project, roster) in rooms {
            if let agent = roster.agents.first(where: { $0.sessionID == session.id }) { return (project, agent) }
        }
        return nil
    }
}

// MARK: Mail ledger begin (self-contained: Tests/Standalone/MailLedgerTests.swift compiles this block alone)

/// When unread mail needs a reminder after a restart.
struct MailRestoreLedger {
    private var seen: Set<String> = []

    /// True only the first time an agent is seen, and only if its mailbox holds letters past the read mark.
    /// A mark beyond the end means the mailbox was rewritten, so it counts as unread like `ashterm inbox` shows it.
    mutating func shouldRestore(agentID: String, read: Int?, length: @autoclosure () -> Int?) -> Bool {
        guard seen.insert(agentID).inserted, let length = length(), length > 0 else { return false }
        let mark = read ?? 0
        return mark < 0 || mark > length || mark < length
    }
}

/// How long letters waited before the recipient read them.
enum MailLatency {
    struct Item: Equatable {
        let key: String
        /// Length of the mailbox right after the letter.
        let mailboxEnd: Int
        let sent: Date
    }

    static func key(message: String, agent: String) -> String { message + ":" + agent }

    /// Keys of the letters read by this `inbox` call: past the old mark, up to the new one, not logged yet.
    static func newlyRead(_ items: [Item], previousMark: Int, mark: Int, logged: Set<String>) -> [String] {
        items.filter { $0.mailboxEnd > max(previousMark, 0) && $0.mailboxEnd <= mark && !logged.contains($0.key) }.map(\.key)
    }

    /// "4 s", "2 min 5 s", "1 h 4 min"; never negative.
    static func describe(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0).rounded())
        if total < 60 { return "\(total) s" }
        if total < 3600 { return total % 60 == 0 ? "\(total / 60) min" : "\(total / 60) min \(total % 60) s" }
        return total % 3600 / 60 == 0 ? "\(total / 3600) h" : "\(total / 3600) h \(total % 3600 / 60) min"
    }
}

// MARK: Mail ledger end

/// Mail bookkeeping of this run: which agents were checked for unread mail, and when letters were read.
@MainActor @Observable
final class MailBook {
    static let shared = MailBook()
    @ObservationIgnored var ledger = MailRestoreLedger()
    /// When each letter was read by each recipient, by `MailLatency.key`.
    private(set) var readAt: [String: Date] = [:]

    func record(_ keys: [String], at date: Date) {
        guard !keys.isEmpty else { return }
        for key in keys where readAt[key] == nil { readAt[key] = date }
        if readAt.count > 10_000 {
            readAt = Dictionary(uniqueKeysWithValues: readAt.sorted { $0.value > $1.value }.prefix(8_000).map { ($0.key, $0.value) })
        }
    }
}
