import SwiftUI

/// A project's chat: letters between agents and the user's messages, with a composer.
struct ChatView: View {
    let projectPath: String
    @Environment(RemoteModel.self) private var model
    @State private var messages: [API.Message] = []
    @State private var loaded = false
    /// Why the first load failed; polling keeps trying, and Try Again tries at once.
    @State private var loadError: String?
    @State private var recipient = ""
    @State private var draft = ""
    @State private var sending = false
    @State private var voice = VoiceInput()
    @FocusState private var composerFocused: Bool

    private var project: API.Project? {
        model.state?.projects.first { $0.path == projectPath }
    }

    var body: some View {
        ScrollView {
            if loaded && messages.isEmpty {
                ContentUnavailableView("No messages yet", systemImage: "bubble.left",
                                       description: Text("Letters between agents and your messages to them appear here."))
                    .padding(.top, 60)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(messages) { message in
                        MessageBubble(message: message)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if !loaded {
                if let loadError {
                    LoadFailedView(message: loadError) { Task { await load() } }
                } else {
                    ProgressView()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let project { composer(for: project) }
        }
        .navigationTitle(project?.name ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink {
                    ProjectTasksView(projectPath: projectPath)
                } label: {
                    Label("Tasks", systemImage: "checklist")
                }
                ConnectionDot()
            }
        }
        .task(id: projectPath) { await poll() }
        .onDisappear { voice.cancel() }
        .voiceErrors(voice)
    }

    // MARK: Composer

    private func composer(for project: API.Project) -> some View {
        VStack(spacing: 8) {
            RecipientMenu(project: project, selection: $recipient)
                .disabled(voice.phase == .sending)
            if voice.showsPanel {
                RecordingPanel(voice: voice, draft: $draft) { audio in
                    await send("", audio: audio)
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Message the agents…", text: $draft, axis: .vertical)
                        .lineLimit(1...6)
                        .focused($composerFocused)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
                    if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending {
                        MicButton(voice: voice)
                    } else {
                        SendButton(disabled: sending) {
                            Task { await send(draft) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.bar)
    }

    // MARK: Loading

    private func poll() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: .seconds(2.5))
        }
    }

    private func load() async {
        guard let client = model.client else { return }
        do {
            let chat = try await client.chat(project: projectPath)
            if chat.messages != messages { messages = chat.messages }
            loaded = true
            loadError = nil
        } catch {
            if !(error is CancellationError) { loadError = error.localizedDescription }
            model.handle(error)
        }
    }

    @discardableResult
    private func send(_ text: String, audio: Data? = nil) async -> Bool {
        guard let client = model.client else { return false }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || audio != nil else { return false }
        sending = true
        defer { sending = false }
        do {
            let chat = try await client.send(API.SendRequest(project: projectPath, to: recipient, text: text, audio: audio))
            // Only what was sent leaves the field: words typed while it was sending stay.
            if audio == nil { draft = Self.remaining(draft, afterSending: text) }
            messages = chat.messages
            return true
        } catch {
            model.handle(error, announce: true)
            return false
        }
    }
}

extension ChatView {
    /// The field after `sent` went out: empty if it still holds just that, the rest if more was typed after it.
    static func remaining(_ draft: String, afterSending sent: String) -> String {
        let current = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current.hasPrefix(sent) else { return draft }
        return String(current.dropFirst(sent.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The first load failed: says why, with Try Again.
struct LoadFailedView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Not loaded", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again", action: retry)
        }
    }
}

/// Everyone, a whole room, or one agent, as in the desktop chat.
struct RecipientMenu: View {
    let project: API.Project
    @Binding var selection: String

    static func label(for selection: String, in project: API.Project) -> String {
        if selection.hasPrefix("agent:"), let agent = project.agents.first(where: { "agent:" + $0.id == selection }) {
            return "\(agent.title) · \(agent.name)"
        }
        if selection.hasPrefix("room:"), let room = project.rooms.first(where: { "room:" + $0.id == selection }) {
            return "Room “\(room.name)”"
        }
        return "Everyone"
    }

    var body: some View {
        Menu {
            Picker("To", selection: $selection) {
                Text("Everyone").tag("")
                ForEach(project.rooms) { room in
                    Section(room.name) {
                        if project.rooms.count > 1 {
                            Text("Whole room “\(room.name)”").tag("room:" + room.id)
                        }
                        ForEach(project.agents.filter { $0.roomID == room.id }) { agent in
                            Text("\(agent.title) · \(agent.name) (\(agent.activity))").tag("agent:" + agent.id)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("To:").foregroundStyle(.secondary)
                Text(Self.label(for: selection, in: project)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
                Spacer()
            }
            .font(.subheadline)
        }
        .onChange(of: project) {
            // The chosen agent may have left the room.
            if Self.label(for: selection, in: project) == "Everyone" { selection = "" }
        }
    }
}

struct MessageBubble: View {
    let message: API.Message

    var body: some View {
        VStack(alignment: message.mine ? .trailing : .leading, spacing: 3) {
            Text(header)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            Text(message.text)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(message.mine ? Color.white : Color.primary)
                .background(message.mine ? Color.accentColor : Color(.secondarySystemBackground),
                            in: .rect(cornerRadius: 18))
            if let status = message.status {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
        .padding(message.mine ? .leading : .trailing, 40)
    }

    private var header: String {
        let when = Calendar.current.isDateInToday(message.date)
            ? message.date.formatted(date: .omitted, time: .shortened)
            : message.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        return "\(message.from) → \(message.to.joined(separator: ", ")) · \(when)"
    }
}

struct SendButton: View {
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up")
                .font(.body.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.accentColor, in: .circle)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel("Send")
    }
}
