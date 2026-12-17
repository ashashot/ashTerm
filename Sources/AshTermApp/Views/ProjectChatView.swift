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
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding([.horizontal, .top], DesignTokens.Spacing.lg)
                .padding(.bottom, DesignTokens.Spacing.xs)
            if let loop = ChatLoopDetector.detect(allMessages.suffix(ChatLoopDetector.rounds * 2).map(ChatLoopDetector.Turn.init)) {
                loopWarning(loop)
            }
            transcript
            composer
                .padding([.horizontal, .bottom], DesignTokens.Spacing.lg)
                .padding(.top, DesignTokens.Spacing.xs)
        }
        .task { store.reloadChat(projectPath) }
    }

    /// `Project chat` with the room filter, as in docs/mockups/02-chat.png.
    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Text("Project chat")
                .font(.system(size: DesignTokens.TextSize.page, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: DesignTokens.Spacing.sm)
            if roster.rooms.count > 1 {
                Picker("Room", selection: $roomFilter) {
                    Text("All rooms").tag("")
                    ForEach(roster.rooms) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Show the letters of one room; sending is not affected")
            }
        }
    }

    /// A non-blocking hint: the agents keep sending each other the same letters and spend tokens.
    private func loopWarning(_ loop: ChatLoopDetector.Loop) -> some View {
        Label("\(loop.first) and \(loop.second) keep repeating the same messages to each other. "
              + "Check whether they are stuck and step in if so.",
              systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: DesignTokens.TextSize.metadata))
            .foregroundStyle(DesignTokens.Status.attention)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .padding(.vertical, DesignTokens.Spacing.xs)
            .background(DesignTokens.Status.attention.opacity(0.1))
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var transcript: some View {
        if messages.isEmpty {
            ContentUnavailableView {
                Label("No messages yet", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text(roster.agents.isEmpty
                     ? "Add agents to a room to chat with them."
                     : allMessages.isEmpty ? "Send a message to the room to start a conversation."
                                           : "No letters in this room yet. Choose All rooms to see the rest.")
            }
            .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.lg) {
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        if index == 0 || !Calendar.current.isDate(messages[index - 1].date, inSameDayAs: message.date) {
                            DaySeparator(date: message.date)
                        }
                        if message.isFromUser { ownLetter(message) } else { agentLetter(message) }
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.lg)
                .padding(.vertical, DesignTokens.Spacing.md)
            }
            .defaultScrollAnchor(.bottom)
        }
    }

    /// An agent's letter: role tile, name, recipient, room and time, then the text, without a bubble.
    private func agentLetter(_ message: ChatMessage) -> some View {
        let agent = roster.agents.first { $0.name == message.from }
        let room = message.roomIDs.first.flatMap { id in roster.rooms.first { $0.id == id }?.name }
        return HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
            Image(systemName: agent.flatMap { store.role(id: $0.roleID)?.icon } ?? "person.crop.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: DesignTokens.Radius.card))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.xs) {
                    Text(message.from)
                        .font(.system(size: DesignTokens.TextSize.emphasizedRow, weight: .semibold))
                        .lineLimit(1)
                        .help(message.fromTitle.map { "\($0) · \(message.from)" } ?? message.from)
                    Text(([addressees(message).map { "→ " + $0 }, room, message.date.formatted(date: .omitted, time: .shortened)])
                        .compactMap(\.self).joined(separator: " · "))
                        .font(.system(size: DesignTokens.TextSize.metadata))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(message.text)
                    .font(.system(size: DesignTokens.TextSize.body))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                deliveryStatus(message)
            }
            Spacer(minLength: DesignTokens.Spacing.xl)
        }
        .accessibilityElement(children: .combine)
    }

    /// The user's letter: a card on the right, `You → Main` and the time above the text.
    private func ownLetter(_ message: ChatMessage) -> some View {
        HStack {
            Spacer(minLength: 120)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sm) {
                    Text("You → \(addressees(message) ?? "Everyone")")
                        .font(.system(size: DesignTokens.TextSize.body, weight: .semibold))
                        .lineLimit(2)
                    Spacer(minLength: DesignTokens.Spacing.sm)
                    Text(message.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: DesignTokens.TextSize.metadata))
                        .foregroundStyle(.secondary)
                }
                Text(message.text)
                    .font(.system(size: DesignTokens.TextSize.body))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                deliveryStatus(message)
            }
            .padding(DesignTokens.Spacing.md)
            .background(Color.accentColor.opacity(0.22), in: .rect(cornerRadius: DesignTokens.Radius.card))
            .frame(maxWidth: 560, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func deliveryStatus(_ message: ChatMessage) -> some View {
        if message.to.contains(where: { $0.agentID != nil }) {
            Text(status(of: message))
                .font(.system(size: DesignTokens.TextSize.caption))
                .foregroundStyle(.secondary)
        }
    }

    /// Who a letter went to, shown apart from the sender: a whole room by its name, everybody as
    /// `Everyone`, the user as `you`; nil for an agent's answer to nobody in particular.
    private func addressees(_ message: ChatMessage) -> String? {
        guard !message.to.isEmpty else { return nil }
        let ids = Set(message.to.compactMap(\.agentID))
        if message.isFromUser, roster.agents.count > 1, ids == Set(roster.agents.map(\.id)) { return "Everyone" }
        if message.isFromUser, ids.count > 1,
           let room = roster.rooms.first(where: { Set(roster.agents(in: $0.id).map(\.id)) == ids }) {
            return room.name
        }
        return message.to.map { $0.agentID == nil ? "you" : $0.name }.joined(separator: ", ")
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

    /// The composer as a card: `To` with the recipient on top, the message and Send below.
    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text("To").foregroundStyle(.secondary)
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
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .fixedSize()
                Spacer()
            }
            .font(.system(size: DesignTokens.TextSize.body))
            .padding(.bottom, DesignTokens.Spacing.sm)
            Divider()
            HStack(alignment: .bottom, spacing: DesignTokens.Spacing.sm) {
                TextField("Message the agents…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: DesignTokens.TextSize.body))
                    .lineLimit(1...6)
                    .onSubmit(send)
                Button("Send", systemImage: "paperplane.fill", action: send)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.system(size: 18))
                    .foregroundStyle(canSend ? Color.accentColor : Color.secondary)
                    .frame(width: 32, height: 32)
                    .disabled(!canSend)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Send (⌘Return). Every recipient spends tokens reading and answering")
            }
            .padding(.top, DesignTokens.Spacing.sm)
        }
        .padding(DesignTokens.Spacing.md)
        .dashboardCardBackground()
    }

    private func send() {
        guard canSend else { return }
        store.sendFromUser(draft, to: recipients, project: projectPath)
        if store.roomError == nil { draft = "" }
    }
}

/// `Today`, `Yesterday` or the date, centred between two hairlines.
private struct DaySeparator: View {
    let date: Date

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            line
            Text(title)
                .font(.system(size: DesignTokens.TextSize.metadata, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()
            line
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isHeader)
    }

    private var line: some View {
        Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
    }

    private var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .complete, time: .omitted)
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
