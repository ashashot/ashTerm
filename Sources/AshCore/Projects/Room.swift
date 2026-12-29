import Foundation

/// One agent of a project room: who it is, what role it plays, with what model.
public struct RoomAgent: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    /// The agent's name in the room; also the name of its mailbox file.
    public var name: String
    public let roleID: String
    /// The preset the agent was launched with ("claude", "claude-local", …).
    /// Changes only when the agent falls back to a local model and back again.
    public var presetID: String
    public var model: String?
    public let startedAt: Date
    /// Whether the agent works in its own git worktree.
    public let worktree: Bool
    /// The folder the agent actually runs in (the worktree, when there is one).
    public let directory: String
    /// The session the agent runs in, when it was launched from ashTerm.
    public var sessionID: String?
    /// The first task the agent was given.
    public var task: String?
    /// The room of the project the agent is in; `nil` in rosters with a single room.
    public var roomID: String?
    /// Who the agent voted for in the running election of its room.
    public var vote: String?
    /// How much of its mailbox the agent has already read, in characters.
    public var inboxRead: Int?
    /// Paused on its own; a paused room pauses its agents as well.
    public var isPaused: Bool?
    /// The agent's own conversation (for Claude Code, what `claude --resume` takes), remembered
    /// while its session runs so the conversation can be picked up after the session closes.
    public var conversationID: String?
    /// Set while the agent runs on a local model because the limits of its own ran out:
    /// the preset and model to switch back to.
    public var fallback: FallbackOrigin?

    /// What an agent ran on before it fell back to a local model.
    public struct FallbackOrigin: Codable, Sendable, Hashable {
        public let presetID: String
        public let model: String?
        public let reason: String
        public let date: Date

        public init(presetID: String, model: String?, reason: String, date: Date = Date()) {
            self.presetID = presetID
            self.model = model
            self.reason = reason
            self.date = date
        }
    }

    public init(id: String = UUID().uuidString, name: String, roleID: String, presetID: String,
                model: String? = nil, startedAt: Date = Date(), worktree: Bool = false, directory: String,
                sessionID: String? = nil, task: String? = nil, roomID: String? = nil) {
        self.roomID = roomID
        self.id = id
        self.name = name
        self.roleID = roleID
        self.presetID = presetID
        self.model = model
        self.startedAt = startedAt
        self.worktree = worktree
        self.directory = directory
        self.sessionID = sessionID
        self.task = task
    }
}

/// One room of a project: a team of agents that write to each other. Other rooms are reached
/// only through the leads.
public struct Room: Identifiable, Codable, Sendable, Hashable {
    /// The room every project starts with; rosters written before there were several belong to it.
    public static let mainID = "main"

    public let id: String
    public var name: String
    /// The agent that leads the room and talks to the other leads.
    public var leadID: String?
    /// Whether the agents are choosing a lead right now.
    public var isElecting: Bool?
    public var isPaused: Bool?

    public init(id: String = String(UUID().uuidString.prefix(8)).lowercased(), name: String) {
        self.id = id
        self.name = name
    }

    public static var main: Room { Room(id: mainID, name: "Main") }
}

/// Everything in `.ashterm/room.json`: the rooms of a project and the agents in them.
public struct Roster: Codable, Sendable, Equatable {
    public var rooms: [Room]
    public var agents: [RoomAgent]
    public var updatedAt: Date

    public init(rooms: [Room] = [.main], agents: [RoomAgent] = [], updatedAt: Date = Date()) {
        self.rooms = rooms
        self.agents = agents
        self.updatedAt = updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rooms = try container.decodeIfPresent([Room].self, forKey: .rooms) ?? []
        self.rooms = rooms.isEmpty ? [.main] : rooms
        agents = try container.decode([RoomAgent].self, forKey: .agents)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    /// The room an agent is in; one without a known room belongs to the first.
    public func roomID(of agent: RoomAgent) -> String {
        if let id = agent.roomID, rooms.contains(where: { $0.id == id }) { return id }
        return rooms.first?.id ?? Room.mainID
    }

    public func agents(in roomID: String) -> [RoomAgent] {
        agents.filter { self.roomID(of: $0) == roomID }
    }

    /// Agents to offer for a task: the running ones of its room, or of the whole project without
    /// a room. The task's present assignee stays among them even when it does not run.
    public func assignable(in roomID: String?, active: Set<String>, current: String?) -> [RoomAgent] {
        (roomID.map(agents(in:)) ?? agents).filter { active.contains($0.id) || $0.id == current }
    }

    /// Moves an agent into a new session. Its name, mailbox, room and lead post stay, so the
    /// team keeps writing to it as before. A fresh conversation forgets the old one.
    public mutating func attach(_ agentID: String, to sessionID: String, keepingConversation: Bool) {
        guard let index = agents.firstIndex(where: { $0.id == agentID }) else { return }
        agents[index].sessionID = sessionID
        if !keepingConversation { agents[index].conversationID = nil }
    }

    /// Moves the agent to a local preset, remembering what it ran on; detaches it from its
    /// session, which the caller closes. `false` when it already runs on a fallback.
    @discardableResult
    public mutating func fallBack(_ agentID: String, toPreset preset: String, model: String?, reason: String) -> Bool {
        guard let index = agents.firstIndex(where: { $0.id == agentID }), agents[index].fallback == nil else { return false }
        let agent = agents[index]
        agents[index].fallback = .init(presetID: agent.presetID, model: agent.model, reason: reason)
        agents[index].presetID = preset
        agents[index].model = model
        agents[index].sessionID = nil
        return true
    }

    /// Puts the agent back on the preset and model it had before the fallback.
    @discardableResult
    public mutating func switchBack(_ agentID: String) -> Bool {
        guard let index = agents.firstIndex(where: { $0.id == agentID }), let origin = agents[index].fallback else { return false }
        agents[index].presetID = origin.presetID
        agents[index].model = origin.model
        agents[index].fallback = nil
        agents[index].sessionID = nil
        return true
    }

    /// Moves an agent to another preset for good, on that preset's own model, and detaches it
    /// from its session, which the caller closes.
    public mutating func move(_ agentID: String, toPreset preset: String) {
        guard let index = agents.firstIndex(where: { $0.id == agentID }) else { return }
        agents[index].presetID = preset
        agents[index].model = nil
        agents[index].fallback = nil
        agents[index].sessionID = nil
    }

    /// Remembers the conversation the agent is in; `false` when it was already known.
    public mutating func remember(conversation: String, of agentID: String) -> Bool {
        guard let index = agents.firstIndex(where: { $0.id == agentID }),
              agents[index].conversationID != conversation
        else { return false }
        agents[index].conversationID = conversation
        return true
    }

    /// Splits the agents a bulk relaunch would act on into those to start, those skipped
    /// as paused and those already running in a live session. With no room given, the whole
    /// project. Pure: the caller supplies which session IDs are alive, so this stays testable.
    public func relaunchTargets(in roomID: String? = nil, liveSessionIDs: Set<String>)
        -> (launch: [RoomAgent], paused: [RoomAgent], running: [RoomAgent]) {
        let members = roomID.map { agents(in: $0) } ?? agents
        var launch: [RoomAgent] = []
        var paused: [RoomAgent] = []
        var running: [RoomAgent] = []
        for agent in members {
            if let sessionID = agent.sessionID, liveSessionIDs.contains(sessionID) {
                running.append(agent)
            } else if isPaused(agent) {
                paused.append(agent)
            } else {
                launch.append(agent)
            }
        }
        return (launch, paused, running)
    }
}

/// The room of a project: `.ashterm/room.json` with the agent roster and `.ashterm/inbox/`
/// with one mailbox per agent. Agents read and write each other's mailboxes to coordinate,
/// so they can work in the same project without getting in each other's way.
public enum RoomStore {
    public static let directoryName = ".ashterm"

    public static func directory(for project: String) -> URL {
        URL(fileURLWithPath: project).appendingPathComponent(directoryName)
    }

    public static func roomURL(for project: String) -> URL {
        directory(for: project).appendingPathComponent("room.json")
    }

    public static func inboxDirectory(for project: String) -> URL {
        directory(for: project).appendingPathComponent("inbox")
    }

    public static func inboxURL(for project: String, agent: String) -> URL {
        inboxDirectory(for: project).appendingPathComponent(sanitize(agent) + ".md")
    }

    /// The roster, or nil when the project has no room (or the file is unreadable).
    public static func load(project: String) -> Roster? {
        guard let data = try? Data(contentsOf: roomURL(for: project)) else { return nil }
        return try? decoder.decode(Roster.self, from: data)
    }

    public static func save(project: String, room: Roster) throws {
        try ProjectAvailability.createMetadataDirectory(directory(for: project), project: project)
        try encoder.encode(room).write(to: roomURL(for: project), options: .atomic)
        ignoreInGit(project)
    }

    /// Adds an agent to the room under a free name; the mailbox is created on the first message.
    @discardableResult
    public static func addAgent(project: String, name: String, roleID: String, presetID: String,
                                model: String?, worktree: Bool, directory: String,
                                sessionID: String? = nil, task: String? = nil, roomID: String? = nil) throws -> RoomAgent {
        var room = load(project: project) ?? Roster()
        let agent = RoomAgent(name: uniqueName(room: room, base: name), roleID: roleID, presetID: presetID,
                              model: model, worktree: worktree, directory: directory,
                              sessionID: sessionID, task: task, roomID: roomID)
        room.agents.append(agent)
        room.updatedAt = Date()
        try save(project: project, room: room)
        return agent
    }

    public static func removeAgent(project: String, id: String) throws {
        try update(project: project) { $0.agents.removeAll { $0.id == id } }
    }

    /// Reads the roster, applies `change` and writes it back.
    public static func update(project: String, _ change: (inout Roster) -> Void) throws {
        var roster = load(project: project) ?? Roster()
        change(&roster)
        roster.updatedAt = Date()
        try save(project: project, room: roster)
    }

    @discardableResult
    public static func addRoom(project: String, name: String) throws -> Room {
        let room = Room(name: name)
        try update(project: project) { $0.rooms.append(room) }
        return room
    }

    public static func renameRoom(project: String, id: String, name: String) throws {
        try update(project: project) { roster in
            if let index = roster.rooms.firstIndex(where: { $0.id == id }) { roster.rooms[index].name = name }
        }
    }

    /// Removes a room together with its agents. The last room stays.
    public static func removeRoom(project: String, id: String) throws {
        try update(project: project) { roster in
            guard roster.rooms.count > 1, roster.rooms.contains(where: { $0.id == id }) else { return }
            let gone = Set(roster.agents(in: id).map(\.id))
            roster.agents.removeAll { gone.contains($0.id) }
            roster.rooms.removeAll { $0.id == id }
        }
    }

    /// A free name for a new agent in `project`: `backend`, `backend-2`, `backend-3`, …
    public static func uniqueName(project: String, base: String) -> String {
        uniqueName(room: load(project: project), base: base)
    }

    private static func uniqueName(room: Roster?, base: String) -> String {
        let root = sanitize(base)
        var name = root
        var counter = 2
        while name == ChatMessage.userName || room?.agents.contains(where: { $0.name == name }) == true {
            name = "\(root)-\(counter)"
            counter += 1
        }
        return name
    }

    /// A name safe for a file name and easy for agents to type.
    public static func sanitize(_ name: String) -> String {
        var result = String(name.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" })
        while result.contains("--") { result = result.replacingOccurrences(of: "--", with: "-") }
        result = String(result.trimmingCharacters(in: CharacterSet(charactersIn: "-.")))
        return result.isEmpty ? "agent" : result
    }

    /// Appends a message to the addressee's mailbox, creating it when needed.
    @discardableResult
    public static func postMessage(project: String, from: String, to: String, text: String) throws -> URL {
        try appendToMailbox(project: project, sender: sanitize(from), to: to, text: text)
    }

    /// Same, with the sender written as given: a letter from another project names its
    /// sender "<project>:<agent>" so the origin stays visible.
    @discardableResult
    public static func postMessage(project: String, rawSender: String, to: String, text: String) throws -> URL {
        try appendToMailbox(project: project, sender: rawSender, to: to, text: text)
    }

    /// Appends the letter at the end of the file under an exclusive lock, so letters posted at
    /// once by several processes all land, and nothing already there is rewritten.
    private static func appendToMailbox(project: String, sender: String, to: String, text: String) throws -> URL {
        let url = inboxURL(for: project, agent: to)
        try ProjectAvailability.createMetadataDirectory(url.deletingLastPathComponent(), project: project)
        let stamp = Date().formatted(date: .abbreviated, time: .shortened)
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = Data("\n---\n\(stamp) from \(sender):\n\(body)\n".utf8)
        try withLockedMailbox(url, flags: O_WRONLY | O_APPEND | O_CREAT, lock: LOCK_EX) { descriptor in
            try entry.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let written = Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    // Nothing written and no error: the disk will not take more, stop.
                    if written == 0 { throw POSIXError(.EIO) }
                    offset += written
                }
            }
        }
        return url
    }

    /// Everything in the agent's mailbox, or nil when there is none.
    public static func readInbox(project: String, agent: String) -> String? {
        try? mailboxText(project: project, agent: agent)
    }

    /// The mailbox's text, nil when it does not exist; other failures throw. A damaged byte
    /// is decoded as a replacement character rather than hiding the whole mailbox.
    private static func mailboxText(project: String, agent: String) throws -> String? {
        let url = inboxURL(for: project, agent: agent)
        do {
            let data = try withLockedMailbox(url, flags: O_RDONLY, lock: LOCK_SH) { descriptor in
                try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).readToEnd() ?? Data()
            }
            return String(decoding: data, as: UTF8.self)
        } catch let error as POSIXError where error.code == .ENOENT {
            return nil
        }
    }

    /// Runs `body` on the open mailbox while holding `lock` on it: writers take it exclusively,
    /// readers shared, so a reader never sees half a letter. A symbolic link is never followed.
    private static func withLockedMailbox<T>(_ url: URL, flags: Int32, lock: Int32,
                                             _ body: (Int32) throws -> T) throws -> T {
        let descriptor = open(url.path, flags | O_CLOEXEC | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        while flock(descriptor, lock) != 0 {
            guard errno == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body(descriptor)
    }

    /// The part of the mailbox the agent has not read yet, or all of it. A mailbox that cannot
    /// be read (other than a missing one) throws and leaves the read mark as it was.
    public static func unread(project: String, agent: RoomAgent, all: Bool = false) throws -> String {
        let text = try mailboxText(project: project, agent: agent.name) ?? ""
        let count = text.count
        // A mark past the end means the file was rewritten, a negative one is damaged:
        // either way the mailbox is shown from the start.
        func after(_ read: Int) -> String {
            all || read < 0 || read > count ? text : String(text.dropFirst(read))
        }
        var fresh = after(agent.inboxRead ?? 0)
        try update(project: project) { roster in
            guard let index = roster.agents.firstIndex(where: { $0.id == agent.id }) else { return }
            // The roster's mark, not the caller's copy: it may be stale after another read.
            fresh = after(roster.agents[index].inboxRead ?? agent.inboxRead ?? 0)
            roster.agents[index].inboxRead = count
        }
        // The whole unread part is handed over and the mark moves to its end, so nothing is
        // silently dropped: a mailbox longer than any display limit used to lose its beginning
        // while still being marked read.
        return fresh.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The room rules every agent receives together with its role: how agents write to each
    /// other and how they stay out of each other's way.
    public static func protocolText(projectDirectory: String, agentName: String, roleTitle: String, roomName: String,
                                   workingDirectory: String? = nil) -> String {
        let project = URL(fileURLWithPath: projectDirectory)
        let name = sanitize(agentName)
        return """
        ## Project room

        You are an agent in the room "\(roomName)" of the project "\(project.lastPathComponent)" (\(projectDirectory)).
        Your name: \(name). Your role: \(roleTitle).

        Talk to other agents only with ashterm commands (never read or change the files in \(directoryName) directly):
        - `ashterm team`: who is in your room, who leads it and whom you may write to;
        - `ashterm inbox`: read new mail; do it at the start of every task;
        - `ashterm msg <name> "<text>"`: write to an agent;
        - `ashterm msg user "<text>"`: answer the user in the project chat: what you only write in your terminal is not seen there;
        - `ashterm tasks` lists accessible tasks. Use `ashterm tasks ID` for details and candidates.
        - On startup run `ashterm tasks`. Inspect your own assignments, resume inProgress work and start todo tasks. Mark work inProgress when starting. Skip blocked and done tasks and those that wait for others.
        - Managers and room leads distribute unassigned work with `ashterm tasks ID assign NAME`.
        - Managers and leads split complex work with `ashterm tasks ID child JSON`; any assignee may report with `ashterm tasks ID report JSON`. `ashterm tasks help` shows the fields.
        - Before marking a task done, record the outcome with `ashterm tasks ID result "TEXT"`.
        - Update progress with `ashterm tasks ID status todo|inProgress|blocked|done`.
        - `ashterm vote <name>`: vote for the room lead while an election runs;
        - `ashterm status "<one or two sentences>"`: the lead updates the project status after notable milestones;
        - `ashterm pause NAME` pauses a teammate and `ashterm resume NAME` continues their session when the user allows this in your room. Use `ashterm launch NAME` for a closed session;
        - `ashterm launch`: a lead whom the user allows to start agents sees the limit, programs and roles; then `ashterm launch NAME` starts a closed agent of the room and `ashterm launch --new ROLE [PROGRAM]` adds one. Start only as many as the work needs: each one spends the user's quota;
        - `ashterm memory`: show the project memory, the decisions, requirements, problems and results the user chose to share with agents; `ashterm team` ends with the same "Project memory" block;
        - `ashterm memory add decision|requirement|problem|result "<text>"`: suggest an entry.

        Read the project memory at the start of a task. Follow its decisions and requirements, and take its
        problems and results into account; if your task contradicts them, ask before you go on.
        Suggest an entry when something will matter beyond the current task: a choice and its reason, a lasting
        requirement, a known problem, an outcome others build on. Keep it to one or two sentences, without secrets.
        Other agents see it only after the user shares it, so tell those who need it now by mail.

        You talk only to the agents of your room. Only the lead talks to other rooms,
        and only to their leads: if you need another room, pass the question to your lead.
        Do not reply to a letter just to confirm you got it.

        Rules that keep agents out of each other's way:
        - Look after your role and your files; do not edit others' files without agreeing by mail.
        - Before changing a shared file (dependencies, configs, CI), warn the team by mail.
        - Do not push or merge other people's branches without agreement.

        \(ProjectWorkspaceInstructions.text(root: workingDirectory ?? projectDirectory))
        """
    }

    /// The room folder is tooling noise, not part of the project: keep it out of git status.
    static func ignoreInGit(_ project: String) {
        let gitignore = URL(fileURLWithPath: project).appendingPathComponent(".gitignore")
        guard let text = try? String(contentsOf: gitignore, encoding: .utf8),
              !text.contains(directoryName)
        else { return }
        let separator = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
        try? (text + separator + directoryName + "/\n").write(to: gitignore, atomically: true, encoding: .utf8)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}