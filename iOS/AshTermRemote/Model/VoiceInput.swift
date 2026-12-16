import AVFoundation
import Foundation
import Observation
import Speech

@MainActor @Observable
final class VoiceInput {
    enum Phase: Equatable {
        case idle, starting, recording, ready, sending
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var level: Float = 0
    private(set) var seconds = 0
    private(set) var recording: Data?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var attempt = UUID()

    var showsPanel: Bool {
        switch phase {
        case .idle, .failed: false
        default: true
        }
    }

    static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 24_000,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 40_000
    ]

    func start() async {
        guard phase == .idle else { return }
        phase = .starting
        let id = attempt
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard id == attempt, phase == .starting else { return }
        guard allowed else {
            phase = .failed("Allow Microphone access for ashTerm in the Settings app.")
            return
        }
        let session = AVAudioSession.sharedInstance()
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        do {
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            // Two minutes of mono AAC at 40 kbps leaves room for the container and JSON encoding.
            let recorder = try AVAudioRecorder(url: url, settings: Self.settings)
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: 120) else { throw VoiceError.unavailable }
            self.recorder = recorder
            phase = .recording
            meter = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled, let self else { return }
                    guard recorder.isRecording else {
                        self.stop()
                        return
                    }
                    recorder.updateMeters()
                    self.level = min(1, max(0, (recorder.averagePower(forChannel: 0) + 50) / 50))
                    self.seconds = Int(recorder.currentTime)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            phase = .failed(error.localizedDescription)
        }
    }

    func stop() {
        guard let recorder else { return }
        let url = recorder.url
        teardown()
        finishRecording(at: url)
    }

    func finishRecording(at url: URL) {
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0 else { throw VoiceError.empty }
            seconds = Int(ceil(Double(file.length) / file.fileFormat.sampleRate))
            let data = try Data(contentsOf: url)
            guard data.count <= 700 * 1024 else { throw VoiceError.tooLarge }
            recording = data
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    static func appendTranscript(_ text: String, to draft: String) -> String {
        let line = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !line.isEmpty else { return draft }
        return draft.isEmpty || draft.last?.isWhitespace == true ? draft + line : draft + " " + line
    }

    @available(iOS 26, *)
    func transcribe(locale: Locale) async throws -> String? {
        guard phase == .ready, let recording else { return nil }
        let id = attempt
        phase = .sending
        defer { if id == attempt { phase = .ready } }
        guard let language = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
            throw VoiceError.language
        }
        let transcriber = DictationTranscriber(locale: language, preset: .longDictation)
        if let assets = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await assets.downloadAndInstall()
        }
        guard id == attempt else { return nil }
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        try recording.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let reader = Task {
            var text = ""
            for try await result in transcriber.results {
                text = Self.appendTranscript(String(result.text.characters), to: text)
            }
            return text
        }
        defer { reader.cancel() }
        try await analyzer.start(inputAudioFile: AVAudioFile(forReading: url), finishAfterFile: true)
        let transcript = try await reader.value
        guard id == attempt else { return nil }
        guard !transcript.isEmpty else { throw VoiceError.silence }
        cancel()
        return transcript
    }

    func send(_ deliver: (Data) async -> Bool) async {
        if phase == .recording { stop() }
        guard phase == .ready, let recording else { return }
        let id = attempt
        phase = .sending
        let sent = await deliver(recording)
        guard id == attempt else { return }
        if sent { cancel() } else { phase = .ready }
    }

    func cancel() {
        attempt = UUID()
        let url = recorder?.url
        teardown()
        if let url { try? FileManager.default.removeItem(at: url) }
        recording = nil
        seconds = 0
        phase = .idle
    }

    private func teardown() {
        meter?.cancel()
        meter = nil
        guard let recorder else { return }
        recorder.stop()
        self.recorder = nil
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func dismissError() {
        if case .failed = phase { phase = .idle }
    }

    private enum VoiceError: LocalizedError {
        case unavailable, empty, tooLarge, language, silence
        var errorDescription: String? {
            switch self {
            case .language: "On-device dictation is unavailable for this language."
            case .silence: "No speech recognized. The recording is still available."
            case .unavailable: "Could not start the microphone."
            case .empty: "No audio was recorded. Try again."
            case .tooLarge: "Recording exceeds 700 KiB. Try a shorter message."
            }
        }
    }
}
