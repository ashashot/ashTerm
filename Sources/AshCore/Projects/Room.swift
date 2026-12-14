import Foundation

/// One agent of a project room: who it is, what role it plays, with what model.
public struct RoomAgent: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    /// The agent's name in the room; also the name of its mailbox file.
    public var name: String
    public let roleID: String
    /// The preset the agent was launched with ("claude", "claude-local", …).
    public let presetID: String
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

    public init(id: String = UUID().uuidString, name: String, roleID: String, presetID: String,
                model: String? = nil, startedAt: Date = Date(), worktree: Bool = false, directory: String,
                sessionID: String? = nil, task: String? = nil) {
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

/// The roster of a project room: which agents live in it and when it last changed.
public struct Room: Codable, Sendable, Equatable {
    public var agents: [RoomAgent]
    public var updatedAt: Date

    public init(agents: [RoomAgent] = [], updatedAt: Date = Date()) {
        self.agents = agents
        self.updatedAt = updatedAt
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
    public static func load(project: String) -> Room? {
        guard let data = try? Data(contentsOf: roomURL(for: project)) else { return nil }
        return try? decoder.decode(Room.self, from: data)
    }

    public static func save(project: String, room: Room) throws {
        try FileManager.default.createDirectory(at: directory(for: project), withIntermediateDirectories: true)
        try encoder.encode(room).write(to: roomURL(for: project), options: .atomic)
        ignoreInGit(project)
    }

    /// Adds an agent to the room under a free name; the mailbox is created on the first message.
    @discardableResult
    public static func addAgent(project: String, name: String, roleID: String, presetID: String,
                                model: String?, worktree: Bool, directory: String,
                                sessionID: String? = nil, task: String? = nil) throws -> RoomAgent {
        var room = load(project: project) ?? Room()
        let agent = RoomAgent(name: uniqueName(room: room, base: name), roleID: roleID, presetID: presetID,
                              model: model, worktree: worktree, directory: directory,
                              sessionID: sessionID, task: task)
        room.agents.append(agent)
        room.updatedAt = Date()
        try save(project: project, room: room)
        return agent
    }

    public static func removeAgent(project: String, id: String) throws {
        guard var room = load(project: project) else { return }
        room.agents.removeAll { $0.id == id }
        room.updatedAt = Date()
        try save(project: project, room: room)
    }

    /// A free name for a new agent in `project`: `backend`, `backend-2`, `backend-3`, …
    public static func uniqueName(project: String, base: String) -> String {
        uniqueName(room: load(project: project), base: base)
    }

    private static func uniqueName(room: Room?, base: String) -> String {
        let root = sanitize(base)
        var name = root
        var counter = 2
        while room?.agents.contains(where: { $0.name == name }) == true {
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
        let url = inboxURL(for: project, agent: to)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stamp = Date().formatted(date: .abbreviated, time: .shortened)
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = "\n---\n\(stamp) от \(sanitize(from)):\n\(body)\n"
        if let existing = try? String(contentsOf: url, encoding: .utf8) {
            try (existing + entry).write(to: url, atomically: true, encoding: .utf8)
        } else {
            try entry.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }

    /// Everything in the agent's mailbox, or nil when there is none.
    public static func readInbox(project: String, agent: String) -> String? {
        try? String(contentsOf: inboxURL(for: project, agent: agent), encoding: .utf8)
    }

    /// The room rules every agent receives together with its role: how agents write to each
    /// other and how they stay out of each other's way.
    public static func protocolText(projectDirectory: String, agentName: String, roleTitle: String) -> String {
        let project = URL(fileURLWithPath: projectDirectory)
        let room = directory(for: projectDirectory).path
        let name = sanitize(agentName)
        return """
        ## Комната проекта

        Ты — агент в комнате проекта «\(project.lastPathComponent)» (\(projectDirectory)).
        Твоё имя в комнате: \(name). Твоя роль: \(roleTitle).

        Переписка с другими агентами:
        - Проверяй свою почту в начале каждой задачи: \(inboxURL(for: projectDirectory, agent: name).path)
        - Написать другому агенту — допиши сообщение в \(room)/inbox/<имя>.md:

          ---
          <дата и время> от \(name):
          <текст сообщения>
          ---

        - Список агентов комнаты и их роли: \(room)/room.json

        Правила, чтобы агенты не мешали друг другу:
        - Отвечай за свою роль и свои файлы; чужие файлы не редактируй без согласования по почте.
        - Прежде чем менять общий файл (зависимости, конфиги, CI), предупреди команду по почте.
        - Не пушь и не мержи чужие ветки без согласования.
        - Папку \(directoryName) не изменяй, кроме своей почты; чужих сообщений не удаляй.
        """
    }

    /// The room folder is tooling noise, not part of the project: keep it out of git status.
    private static func ignoreInGit(_ project: String) {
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