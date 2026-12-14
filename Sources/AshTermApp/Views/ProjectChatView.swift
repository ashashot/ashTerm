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

    private var messages: [ChatMessage] {
        let all = store.chats[projectPath] ?? []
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
            transcript
            Divider()
            composer
        }
        .task { store.reloadChat(projectPath) }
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
            if mine {
                Text(status(of: message))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(mine ? .leading : .trailing, 60)
    }

    /// Where the user's letter is, per recipient when there are several.
    private func status(of message: ChatMessage) -> String {
        let states = message.to.map { recipient -> (name: String, state: String) in
            guard let agent = roster.agents.first(where: { $0.id == recipient.agentID }) else {
                return (recipient.name, "removed from the room")
            }
            if (agent.inboxRead ?? 0) >= recipient.mailboxEnd { return (recipient.name, "read") }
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
