import Foundation

/// One line of the project chat: a letter between agents, or between the user and agents.
public struct ChatMessage: Identifiable, Codable, Sendable, Equatable {
    /// The name the user writes under; no agent can take it.
    public static let userName = "user"

    public struct Recipient: Codable, Sendable, Equatable {
        /// `nil` when the recipient is the user.
        public let agentID: String?
        public let name: String
        /// Length of the agent's mailbox right after this letter: the agent has read the letter
        /// once it has read that far.
        public let mailboxEnd: Int
    }

    public let id: String
    public let date: Date
    public let from: String
    /// The sender's role at the time, so it stays known after the agent is removed.
    public let fromTitle: String?
    public let to: [Recipient]
    /// Rooms of everyone involved, for the room filter.
    public let roomIDs: [String]
    public let text: String

    public var isFromUser: Bool { from == Self.userName }
}

extension RoomStore {
    public static func chatURL(for project: String) -> URL {
        directory(for: project).appendingPathComponent("chat.jsonl")
    }

    /// Delivers a letter to the mailboxes of `recipients` and writes it into the project chat.
    /// - Parameters:
    ///   - sender: the writing agent; `nil` for the user.
    ///   - recipients: empty when an agent answers the user.
    @discardableResult
    public static func send(project: String, from sender: RoomAgent?, fromTitle: String? = nil,
                            to recipients: [RoomAgent], text: String) throws -> ChatMessage {
        let roster = load(project: project) ?? Roster()
        let from = sender?.name ?? ChatMessage.userName
        var delivered: [ChatMessage.Recipient] = []
        for agent in recipients {
            try postMessage(project: project, from: from, to: agent.name, text: text)
            let end = readInbox(project: project, agent: agent.name)?.count ?? 0
            delivered.append(.init(agentID: agent.id, name: agent.name, mailboxEnd: end))
        }
        if recipients.isEmpty {
            delivered = [.init(agentID: nil, name: ChatMessage.userName, mailboxEnd: 0)]
        }
        let involved = (recipients + [sender].compactMap(\.self)).map { roster.roomID(of: $0) }
        let message = ChatMessage(id: UUID().uuidString, date: Date(), from: from, fromTitle: fromTitle, to: delivered,
                                  roomIDs: Array(Set(involved)).sorted(),
                                  text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        try append(message, project: project)
        return message
    }

    /// A letter from a lead of one project to a lead of another. The sender is the string
    /// "<project>:<agent>", so the origin stays visible in the mailbox and the chat.
    @discardableResult
    public static func sendCrossProject(project: String, from sender: String, fromTitle: String? = nil,
                                        to recipient: RoomAgent, text: String) throws -> ChatMessage {
        try postMessage(project: project, rawSender: sender, to: recipient.name, text: text)
        let end = readInbox(project: project, agent: recipient.name)?.count ?? 0
        let roster = load(project: project) ?? Roster()
        let message = ChatMessage(id: UUID().uuidString, date: Date(), from: sender, fromTitle: fromTitle,
                                  to: [.init(agentID: recipient.id, name: recipient.name, mailboxEnd: end)],
                                  roomIDs: [roster.roomID(of: recipient)],
                                  text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        try append(message, project: project)
        return message
    }

    /// The latest messages of the project chat, oldest first.
    public static func chat(project: String, limit: Int = 500) -> [ChatMessage] {
        guard limit > 0, let data = try? chatTail(at: chatURL(for: project), limit: limit) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // A damaged line loses one message, not the whole chat.
        return data.split(separator: 0x0A).suffix(limit).compactMap {
            try? decoder.decode(ChatMessage.self, from: $0)
        }
    }

    /// Scan backwards in blocks. Count complete nonempty lines before decoding so a
    /// block boundary can safely fall inside a UTF-8 character or a long message.
    private static func chatTail(at url: URL, limit: Int) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var offset = try file.seekToEnd()
        var blocks: [Data] = []
        var remaining = limit
        var inLine = false
        while offset > 0 && remaining > 0 {
            let size = min(offset, 64 * 1024)
            offset -= size
            try file.seek(toOffset: offset)
            guard let block = try file.read(upToCount: Int(size)), block.count == Int(size) else {
                throw CocoaError(.fileReadUnknown)
            }
            blocks.append(block)
            for byte in block.reversed() {
                if byte != 0x0A {
                    inLine = true
                } else if inLine {
                    inLine = false
                    remaining -= 1
                    if remaining == 0 { break }
                }
            }
        }
        return blocks.reversed().reduce(into: Data()) { $0.append($1) }
    }

    private static func append(_ message: ChatMessage, project: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // One message per line: no pretty printing, newlines inside the text stay escaped.
        var line = try encoder.encode(message)
        line.append(0x0A)
        let url = chatURL(for: project)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        ignoreInGit(project)
        guard FileManager.default.fileExists(atPath: url.path) else {
            try line.write(to: url)
            return
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }
}
