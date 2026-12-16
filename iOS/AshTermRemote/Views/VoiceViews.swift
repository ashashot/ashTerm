import SwiftUI

/// The microphone button shown in place of Send while the field is empty.
struct MicButton: View {
    let voice: VoiceInput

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
        .accessibilityLabel("Record voice message")
    }
}

struct RecordingPanel: View {
    let voice: VoiceInput
    @Binding var draft: String
    @State private var transcriptionError: String?
    let onSend: (Data) async -> Bool

    var body: some View {
        HStack(spacing: 10) {
            Button("Discard recording", systemImage: "xmark") { voice.cancel() }
                .disabled(voice.phase == .sending)
            if voice.phase == .starting || voice.phase == .sending {
                Spacer()
                ProgressView()
                Spacer()
            } else {
                LevelMeter(level: voice.level)
                    .frame(height: 24)
                Text(Duration.seconds(voice.seconds).formatted(.time(pattern: .minuteSecond)))
                    .font(.subheadline.monospacedDigit())
                if voice.phase == .recording {
                    Button("Stop recording", systemImage: "stop.fill") { voice.stop() }
                }
                if #available(iOS 26, *), voice.phase == .ready {
                    Menu("Transcribe to draft", systemImage: "text.bubble") {
                        Button("Device language") { transcribe(.current) }
                        Button("Russian") { transcribe(Locale(identifier: "ru-RU")) }
                        Button("English") { transcribe(Locale(identifier: "en-US")) }
                        Text("On-device dictation may download a language model.")
                    }
                }
                SendButton(disabled: false) {
                    Task { await voice.send(onSend) }
                }
                .accessibilityLabel("Send voice message")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .frame(minHeight: 44)
        .alert("Transcription", isPresented: Binding(get: { transcriptionError != nil }, set: { if !$0 { transcriptionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(transcriptionError ?? "") }
    }

    @available(iOS 26, *)
    private func transcribe(_ locale: Locale) {
        Task {
            do {
                if let text = try await voice.transcribe(locale: locale) {
                    draft = VoiceInput.appendTranscript(text, to: draft)
                }
            } catch { transcriptionError = error.localizedDescription }
        }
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

/// Recording errors and microphone permission guidance.
struct VoiceErrorAlert: ViewModifier {
    let voice: VoiceInput

    private var message: String? {
        if case let .failed(message) = voice.phase { return message }
        return nil
    }

    func body(content: Content) -> some View {
        content.alert("Voice Recording", isPresented: Binding(get: { message != nil }, set: { if !$0 { voice.dismissError() } })) {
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
