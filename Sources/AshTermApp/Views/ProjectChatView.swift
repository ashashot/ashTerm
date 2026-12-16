import AshCore
import SwiftUI

/// The project chat: what the agents write to each other, and the user's own letters to them.
struct ProjectChatView: View {
    let projectPath: String
    @Environment(SessionStore.self) private var store
    /// Room ID shown; empty for all rooms.
    @State private var roomFilter = ""
    /// Empty for everybody, `room:<id>` or `agent:<id>`.
    @State private var recipient = ""
    @State private var draft = ""

    private var roster: Roster { store.rooms[projectPath] ?? Roster() }

    private var allMessages: [ChatMessage] { store.chats[projectPath] ?? [] }

    private var messages: [ChatMessage] {
        let all = allMessages
        guard roster.rooms.contains(where: { $0.id == roomFilter }) else { return all }
        return all.filter { $0.roomIDs.contains(roomFilter) }
    }

    /// Agents the composed message goes to.
    private var recipients: [RoomAgent] {
        if recipient.hasPrefix("agent:") {
            return roster.agents.filter { "agent:" + $0.id == recipient }
        }
        if recipient.hasPrefix("room:") {
            return roster.agents(in: String(recipient.dropFirst("room:".count)))
        }
        return roster.agents
    }

    private var canSend: Bool {
        !recipients.isEmpty && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if roster.rooms.count > 1 {
                Picker("Room", selection: $roomFilter) {
                    Text("All rooms").tag("")
                    ForEach(roster.rooms) { Text($0.name).tag($0.id) }
                }
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 20)
            }
            if let loop = ChatLoopDetector.detect(allMessages.suffix(ChatLoopDetector.rounds * 2).map(ChatLoopDetector.Turn.init)) {
                loopWarning(loop)
            }
            transcript
            Divider()
            composer
        }
        .task { store.reloadChat(projectPath) }
    }

    /// A non-blocking hint: the agents keep sending each other the same letters and spend tokens.
    private func loopWarning(_ loop: ChatLoopDetector.Loop) -> some View {
        Label("\(loop.first) and \(loop.second) keep repeating the same messages to each other. "
              + "Check whether they are stuck and step in if so.",
              systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.1))
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var transcript: some View {
        if messages.isEmpty {
            ContentUnavailableView(
                "No messages yet",
                systemImage: "bubble.left.and.bubble.right",
                description: Text(roster.agents.isEmpty
                    ? "Add agents to a room to chat with them."
                    : "Letters between agents and your messages to them appear here.")
            )
            .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(messages) { bubble($0) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .defaultScrollAnchor(.bottom)
        }
    }

    private func bubble(_ message: ChatMessage) -> some View {
        let mine = message.isFromUser
        let sender = mine ? "You" : [message.fromTitle, message.from].compactMap(\.self).joined(separator: " · ")
        let addressees = message.to.map { $0.agentID == nil ? "you" : $0.name }.joined(separator: ", ")
        return VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
            Text("\(sender) → \(addressees) · \(message.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(message.text)
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(mine ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10))
            if message.to.contains(where: { $0.agentID != nil }) {
                Text(status(of: message))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(mine ? .leading : .trailing, 60)
    }

    /// Where a letter is, per recipient when there are several.
    private func status(of message: ChatMessage) -> String {
        let states = message.to.map { recipient -> (name: String, state: String) in
            guard let agent = roster.agents.first(where: { $0.id == recipient.agentID }) else {
                return (recipient.name, "removed from the room")
            }
            if (agent.inboxRead ?? 0) >= recipient.mailboxEnd {
                // Only letters read in this run have a time.
                guard let readAt = MailBook.shared.readAt[MailLatency.key(message: message.id, agent: agent.id)] else {
                    return (recipient.name, "read")
                }
                return (recipient.name, "read after " + MailLatency.describe(readAt.timeIntervalSince(message.date)))
            }
            let state = switch store.activity(of: agent) {
            case .closed, .idle: "not delivered, the agent is not running"
            case .paused: "waits until the agent is resumed"
            default: "waiting to be read"
            }
            return (recipient.name, state)
        }
        if states.count == 1 { return states[0].state.prefix(1).uppercased() + states[0].state.dropFirst() }
        return states.map { "\($0.name): \($0.state)" }.joined(separator: " · ")
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Picker("To", selection: $recipient) {
                Text("Everyone").tag("")
                ForEach(roster.rooms) { room in
                    Section(room.name) {
                        if roster.rooms.count > 1 {
                            Text("Whole room “\(room.name)”").tag("room:" + room.id)
                        }
                        ForEach(roster.agents(in: room.id)) { agent in
                            Text("\(store.role(id: agent.roleID)?.title ?? agent.roleID) · \(agent.name)")
                                .tag("agent:" + agent.id)
                        }
                    }
                }
            }
            .labelsHidden()
            .fixedSize()
            TextField("Message the agents…", text: $draft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...6)
                .onSubmit(send)
            Button("Send", systemImage: "paperplane.fill", action: send)
                .disabled(!canSend)
                .help("Every recipient spends tokens reading and answering")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func send() {
        guard canSend else { return }
        store.sendFromUser(draft, to: recipients, project: projectPath)
        if store.roomError == nil { draft = "" }
    }
}

// MARK: ChatLoopDetector begin (self-contained: Tests/Standalone/ChatLoopDetectorTests.swift compiles this block alone)

/// Spots two agents who keep answering each other with the same letters.
enum ChatLoopDetector {
    /// Rounds (a letter and its answer) that must repeat unchanged to count as a loop.
    static let rounds = 3

    /// The part of a chat message that matters here.
    struct Turn: Equatable {
        let from: String
        /// Names of the recipients; a letter to the user or to several agents never counts.
        let to: [String]
        let text: String
        let fromUser: Bool
    }

    struct Loop: Equatable {
        let first: String
        let second: String
    }

    /// A loop exists when the chat ends with `rounds` identical rounds between the same two agents:
    /// each letter goes to one agent only, the senders alternate and nobody else (the user included)
    /// has written in between.
    static func detect(_ turns: [Turn]) -> Loop? {
        let tail = Array(turns.suffix(rounds * 2))
        guard tail.count == rounds * 2 else { return nil }
        for turn in tail {
            guard !turn.fromUser, turn.to.count == 1, turn.to[0] != "user", turn.to[0] != turn.from,
                  !normalized(turn.text).isEmpty else { return nil }
        }
        let first = tail[0], second = tail[1]
        guard first.from != second.from, first.to == [second.from], second.to == [first.from] else { return nil }
        for (index, turn) in tail.enumerated() {
            let model = index.isMultiple(of: 2) ? first : second
            guard turn.from == model.from, turn.to == model.to,
                  normalized(turn.text) == normalized(model.text) else { return nil }
        }
        return Loop(first: first.from, second: second.from)
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension ChatLoopDetector.Turn {
    init(_ message: ChatMessage) {
        self.init(from: message.from, to: message.to.map(\.name), text: message.text, fromUser: message.isFromUser)
    }
}

// MARK: ChatLoopDetector end
