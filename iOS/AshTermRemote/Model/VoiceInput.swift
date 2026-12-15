import AVFoundation
import Foundation
import Observation
import Speech

/// Dictation for the composers: records the microphone and turns speech into text as it goes,
/// on the phone itself when the language allows it. The text, not the audio, is what goes to the Mac.
@MainActor @Observable
final class VoiceInput {
    enum Phase: Equatable {
        case idle
        case starting
        case recording
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// What has been recognized so far; grows while the user speaks.
    private(set) var transcript = ""
    /// Microphone loudness, 0…1, for the level meter.
    private(set) var level: Float = 0
    private(set) var startedAt: Date?

    /// The language to recognize, e.g. `ru-RU`; kept between launches.
    var localeID: String {
        didSet { UserDefaults.standard.set(localeID, forKey: Self.localeKey) }
    }

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    /// Text of earlier recognition passes: a pause can end one pass, and the next one starts empty.
    @ObservationIgnored private var committed = ""
    /// Passes that ended in an error with nothing heard; a few in a row mean the recognizer is not working.
    @ObservationIgnored private var failedPasses = 0

    private static let localeKey = "voiceLocale"

    init() {
        localeID = UserDefaults.standard.string(forKey: Self.localeKey)
            ?? Self.defaultLocale(preferred: Locale.preferredLanguages, supported: Self.supportedLocaleIDs)
    }

    var isRecording: Bool { phase == .recording || phase == .starting }

    // MARK: Languages

    static var supportedLocaleIDs: [String] {
        SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted()
    }

    /// The languages offered in the menu: the phone's preferred ones that dictation supports, then English.
    var menuLocaleIDs: [String] {
        let supported = Set(Self.supportedLocaleIDs.map(Self.normalize))
        var result: [String] = []
        for id in Locale.preferredLanguages.map(Self.normalize) + ["en-US", "ru-RU", localeID] {
            if let match = Self.match(id, in: supported), !result.contains(match) { result.append(match) }
        }
        return result
    }

    static func displayName(of localeID: String) -> String {
        Locale.current.localizedString(forIdentifier: localeID) ?? localeID
    }

    /// The first preferred language dictation supports; English when none is.
    static func defaultLocale(preferred: [String], supported: [String]) -> String {
        let supported = Set(supported.map(normalize))
        for id in preferred.map(normalize) {
            if let match = match(id, in: supported) { return match }
        }
        return "en-US"
    }

    /// `ru` or `ru_RU` → `ru-RU`-style identifiers, so both spellings compare equal.
    static func normalize(_ id: String) -> String {
        id.replacingOccurrences(of: "_", with: "-")
    }

    /// The exact identifier, or the first supported one in the same language (`ru` → `ru-RU`).
    static func match(_ id: String, in supported: Set<String>) -> String? {
        if supported.contains(id) { return id }
        let language = id.split(separator: "-").first.map(String.init) ?? id
        return supported.sorted().first { $0.split(separator: "-").first.map(String.init) == language }
    }

    // MARK: Recording

    func start() async {
        guard !isRecording else { return }
        transcript = ""
        committed = ""
        failedPasses = 0
        level = 0
        phase = .starting

        guard await Self.requestPermissions() else {
            phase = .failed("Allow Microphone and Speech Recognition for ashTerm in the Settings app.")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)), recognizer.isAvailable else {
            phase = .failed("Dictation in \(Self.displayName(of: localeID)) is not available right now.")
            return
        }
        self.recognizer = recognizer
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { throw VoiceError.noMicrophone }
            let request = Self.makeRequest(for: recognizer)
            input.installTap(onBus: 0, bufferSize: 1024, format: format,
                             block: Self.tap(request: request) { [weak self] level in self?.level = level })
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.request = request
            startedAt = Date()
            phase = .recording
            beginPass(request: request, recognizer: recognizer)
        } catch {
            teardown()
            phase = .failed(error.localizedDescription)
        }
    }

    /// Stops listening and returns the text, after the recognizer has had a moment to finish the last words.
    @discardableResult
    func finish() async -> String {
        guard isRecording else { return transcript }
        request?.endAudio()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        // The final result arrives shortly after the audio ends.
        for _ in 0..<15 where task != nil && task?.state != .completed {
            try? await Task.sleep(for: .milliseconds(100))
        }
        teardown()
        phase = .idle
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        task?.cancel()
        teardown()
        transcript = ""
        phase = .idle
    }

    func dismissError() {
        if case .failed = phase { phase = .idle }
    }

    private func beginPass(request: SFSpeechAudioBufferRecognitionRequest, recognizer: SFSpeechRecognizer) {
        task = recognizer.recognitionTask(with: request, resultHandler: Self.resultHandler { [weak self] text, isFinal, error in
            self?.receive(text: text, isFinal: isFinal, error: error)
        })
    }

    private func receive(text: String?, isFinal: Bool, error: Error?) {
        guard phase == .recording else { return }
        if let text {
            transcript = Self.join(committed, text)
        }
        guard isFinal || error != nil else { return }
        if let error, text == nil {
            failedPasses += 1
            if failedPasses >= 3 {
                let heard = transcript
                teardown()
                transcript = heard
                phase = .failed(error.localizedDescription)
                return
            }
        } else {
            failedPasses = 0
        }
        // A long pause ends a pass while the user may still be talking: keep the text, listen again.
        committed = transcript
        guard let engine, engine.isRunning, let recognizer else { return }
        let request = Self.makeRequest(for: recognizer)
        engine.inputNode.removeTap(onBus: 0)
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: engine.inputNode.outputFormat(forBus: 0),
                                    block: Self.tap(request: request) { [weak self] level in self?.level = level })
        self.request = request
        beginPass(request: request, recognizer: recognizer)
    }

    static func join(_ first: String, _ second: String) -> String {
        let a = first.trimmingCharacters(in: .whitespaces), b = second.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    private func teardown() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        request = nil
        task = nil
        recognizer = nil
        startedAt = nil
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Off the main actor
    // The audio tap and the recognizer call back on their own threads: these closures are made
    // outside the main actor, so they do not inherit its isolation, and hop back to it themselves.

    private nonisolated static func makeRequest(for recognizer: SFSpeechRecognizer) -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        // On the phone when the language model is installed: nothing leaves the device and there is no time limit.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        return request
    }

    private nonisolated static func tap(
        request: SFSpeechAudioBufferRecognitionRequest,
        level: @escaping @MainActor @Sendable (Float) -> Void
    ) -> AVAudioNodeTapBlock {
        let request = UncheckedBox(request)
        return { buffer, _ in
            request.value.append(buffer)
            let value = rms(of: buffer)
            Task { @MainActor in level(value) }
        }
    }

    private nonisolated static func resultHandler(
        _ deliver: @escaping @MainActor @Sendable (String?, Bool, Error?) -> Void
    ) -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failure = error.map { UncheckedBox<Error>($0) }
            Task { @MainActor in deliver(text, isFinal, failure?.value) }
        }
    }

    /// Loudness of a buffer mapped to 0…1 for the meter (−50 dB is silence).
    nonisolated static func rms(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += channel[index] * channel[index] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        let decibels = 20 * log10(max(rms, 0.000_01))
        return min(max((decibels + 50) / 50, 0), 1)
    }

    private nonisolated static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    enum VoiceError: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "No microphone is available." }
    }
}

/// Carries a value the compiler cannot prove `Sendable` to a thread where it is safe to use:
/// the recognition request is documented as safe to append to from the audio thread.
private struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
