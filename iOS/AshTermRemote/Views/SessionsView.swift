import SwiftUI

/// The sessions running in ashTerm; each opens its live screen.
struct SessionsView: View {
    @Environment(RemoteModel.self) private var model

    var body: some View {
        @Bindable var navigation = Navigation.shared
        NavigationStack(path: $navigation.sessions) {
            Group {
                if let state = model.state {
                    if state.sessions.isEmpty {
                        ContentUnavailableView("No sessions", systemImage: "terminal",
                                               description: Text("Nothing is open in ashTerm."))
                    } else {
                        List(state.sessions) { session in
                            NavigationLink(value: SessionLink(id: session.id)) {
                                SessionRow(session: session)
                            }
                        }
                        .refreshable { await model.refreshState() }
                    }
                } else {
                    ConnectingView()
                }
            }
            .navigationTitle("Sessions")
            .navigationDestination(for: SessionLink.self) { link in
                SessionView(sessionID: link.id)
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionDot() } }
        }
    }
}

struct SessionRow: View {
    let session: API.Session

    /// The pill for a session status as ashTerm reports it; nil when there is nothing worth showing.
    static func pill(for status: String?) -> (text: String, kind: Pill.Kind)? {
        switch status {
        case "needsAttention": ("needs you", .attention)
        case "waitingForInput": ("waiting", .plain)
        case "working": ("working", .working)
        default: nil
        }
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title).font(.headline).lineLimit(1)
                Text(session.detail ?? session.directory)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            if let pill = Self.pill(for: session.status) {
                Pill(text: pill.text, kind: pill.kind)
            }
        }
        .padding(.vertical, 2)
    }
}

/// A session's screen, refreshed every second, with keys and a line to type when the Mac allows it.
struct SessionView: View {
    let sessionID: String
    @Environment(RemoteModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var screen: API.Screen?
    @State private var line = ""
    @State private var loadError: String?
    @State private var voice = VoiceInput()
    @FocusState private var lineFocused: Bool

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(screen?.text ?? "…")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color(white: 0.9))
                .textSelection(.enabled)
                .fixedSize()
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .defaultScrollAnchor(.bottomLeading)
        .defaultScrollAnchor(.bottomLeading, for: .sizeChanges)
        .overlay {
            if screen == nil, let loadError {
                LoadFailedView(message: loadError) { Task { await refresh() } }
                    .background(Color(.systemBackground))
            }
        }
        .background(Color(white: 0.07))
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { composer }
        .navigationTitle(screen?.title ?? model.state?.sessions.first { $0.id == sessionID }?.title ?? "Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionDot() } }
        .task(id: sessionID) { await poll() }
        .onDisappear { voice.cancel() }
        .onChange(of: screen?.canType) {
            if screen?.canType != true { voice.cancel() }
        }
        .voiceErrors(voice)
    }

    @ViewBuilder
    private var composer: some View {
        if let screen {
            if screen.canType {
                VStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(API.keys, id: \.key) { item in
                                Button(item.label) { Task { await press(item.key) } }
                                    .font(.subheadline.monospaced())
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                    if voice.showsPanel {
                        RecordingPanel(voice: voice, draft: $line) { audio in
                            await send(API.InputRequest(id: sessionID, text: nil, key: nil, audio: audio))
                        }
                        .padding(.horizontal, 10)
                    } else {
                        HStack(spacing: 8) {
                            TextField("Type a line…", text: $line)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.send)
                                .focused($lineFocused)
                                .onSubmit { Task { await submit() } }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
                            MicButton(voice: voice)
                            SendButton(disabled: false) { Task { await submit() } }
                        }
                        .padding(.horizontal, 10)
                    }
                }
                .padding(.vertical, 8)
                .background(.bar)
            } else {
                Text(model.state?.allowsTyping == false
                     ? "Read only. Allow typing in ashTerm → Settings → Remote."
                     : "Read only: the session is paused.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(10)
                    .background(.bar)
            }
        }
    }

    private func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func refresh() async {
        guard let client = model.client else { return }
        do {
            let screen = try await client.screen(id: sessionID)
            if screen != self.screen { self.screen = screen }
            loadError = nil
        } catch APIError.server(404, _) {
            model.show("The session was closed")
            dismiss()
        } catch {
            if !(error is CancellationError) { loadError = error.localizedDescription }
            model.handle(error)
        }
    }

    private func submit() async {
        let text = line
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return await press("enter") }
        // The line stays in the field when it could not be sent.
        guard await send(API.InputRequest(id: sessionID, text: text, key: nil)) else { return }
        if line == text { line = "" }
        lineFocused = true
    }

    private func press(_ key: String) async {
        await send(API.InputRequest(id: sessionID, text: nil, key: key))
    }

    @discardableResult
    private func send(_ request: API.InputRequest) async -> Bool {
        guard let client = model.client else { return false }
        do {
            try await client.input(request)
            try? await Task.sleep(for: .milliseconds(250))
            await refresh()
            return true
        } catch {
            model.handle(error, announce: true)
            return false
        }
    }
}
