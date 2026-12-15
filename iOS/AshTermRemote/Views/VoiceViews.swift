import SwiftUI

/// The microphone button shown in place of Send while the field is empty.
/// Tap to dictate; touch and hold to pick the language.
struct MicButton: View {
    @Bindable var voice: VoiceInput

    var body: some View {
        Button {
            Task { await voice.start() }
        } label: {
            Image(systemName: "mic.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.accentColor, in: .circle)
        }
        .accessibilityLabel("Dictate")
        .accessibilityHint("Touch and hold to choose the language")
        .contextMenu {
            Picker("Dictation Language", selection: $voice.localeID) {
                ForEach(voice.menuLocaleIDs, id: \.self) { id in
                    Text(VoiceInput.displayName(of: id)).tag(id)
                }
            }
        }
    }
}

/// Replaces the text field while recording: what has been heard so far, a level meter and a timer,
/// with Cancel, Done (into the field, to edit) and Send.
struct RecordingPanel: View {
    let voice: VoiceInput
    /// Puts the text into the composer's field.
    let onInsert: (String) -> Void
    /// Sends the text at once.
    let onSend: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(voice.transcript.isEmpty ? "Listening…" : voice.transcript)
                        .foregroundStyle(voice.transcript.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("end")
                }
                .frame(maxHeight: 120)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: voice.transcript) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))

            HStack(spacing: 12) {
                Button {
                    voice.cancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(Color(.tertiarySystemFill), in: .circle)
                }
                .accessibilityLabel("Cancel")

                LevelMeter(level: voice.level)
                    .frame(height: 24)

                if let started = voice.startedAt {
                    Text(timerInterval: started...Date.distantFuture, countsDown: false)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 40)
                }

                Button {
                    Task { onInsert(await voice.finish()) }
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(Color(.tertiarySystemFill), in: .circle)
                }
                .accessibilityLabel("Stop and edit")

                SendButton(disabled: voice.transcript.trimmingCharacters(in: .whitespaces).isEmpty) {
                    Task {
                        let text = await voice.finish()
                        if !text.isEmpty { onSend(text) }
                    }
                }
            }
        }
        .tint(.primary)
    }
}

/// Bars that follow the microphone level, newest on the right.
struct LevelMeter: View {
    let level: Float
    @State private var history: [Float] = Array(repeating: 0, count: 28)

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(history.indices, id: \.self) { index in
                Capsule()
                    .fill(Color.red.opacity(0.85))
                    .frame(width: 3, height: max(3, CGFloat(history[index]) * 24))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.linear(duration: 0.08), value: history)
        .onChange(of: level) {
            history.removeFirst()
            history.append(level)
        }
        .accessibilityHidden(true)
    }
}

/// An alert for dictation errors (permissions, language not available).
struct VoiceErrorAlert: ViewModifier {
    let voice: VoiceInput

    private var message: String? {
        if case let .failed(message) = voice.phase { return message }
        return nil
    }

    func body(content: Content) -> some View {
        content.alert("Dictation", isPresented: Binding(get: { message != nil }, set: { if !$0 { voice.dismissError() } })) {
            if message?.contains("Settings app") == true {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(message ?? "")
        }
    }
}

extension View {
    func voiceErrors(_ voice: VoiceInput) -> some View { modifier(VoiceErrorAlert(voice: voice)) }
}
