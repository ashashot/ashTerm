import AppKit
import SwiftTerm

/// SwiftTerm's local-process view plus the signals ashTerm needs: programs asking for the
/// user's attention (bell, OSC 9 / OSC 777 notifications) and the user typing.
final class AshTerminalView: LocalProcessTerminalView {
    /// Called on the main thread with the notification text, if the program sent any.
    var onAttention: ((String?) -> Void)?
    var onUserInput: (() -> Void)?
    var onShellEvent: ((ShellEvent) -> Void)?
    var onFocus: (() -> Void)?
    /// Input typed into a paused session would run all at once on resume, so it is refused.
    var isFrozen = false
    /// When the program last printed and the user last typed, to tell an idle agent.
    private(set) var lastOutputAt = Date()
    private(set) var lastInputAt = Date.distantPast
    /// Bumped on every chunk of output; `screenText` is rebuilt only when it moves, so an idle
    /// session costs nothing to read instead of translating every screen row once a second.
    private var outputGeneration = 0
    private var cachedScreen: (generation: Int, text: String)?

    override func dataReceived(slice: ArraySlice<UInt8>) {
        lastOutputAt = Date()
        outputGeneration += 1
        super.dataReceived(slice: slice)
    }

    /// The text visible on the screen right now.
    var screenText: String {
        if let cachedScreen, cachedScreen.generation == outputGeneration { return cachedScreen.text }
        let terminal = getTerminal()
        let text = (0..<terminal.rows).compactMap { terminal.getLine(row: $0)?.translateToString(trimRight: true) }
            .joined(separator: "\n")
        cachedScreen = (outputGeneration, text)
        return text
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        registerNotificationHandlers()
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func registerNotificationHandlers() {
        let terminal = getTerminal()
        // iTerm2-style `ESC ] 9 ; text BEL`. `9;4;…` is a progress report, not a notification.
        terminal.registerOscHandler(code: 9) { [weak self] data in
            let text = String(decoding: data, as: UTF8.self)
            guard !text.hasPrefix("4;") else { return }
            self?.raiseAttention(text.isEmpty ? nil : text)
        }
        terminal.registerOscHandler(code: ShellIntegration.oscCode) { [weak self] data in
            guard let event = ShellEvent(payload: String(decoding: data, as: UTF8.self)) else { return }
            self?.deliver(event)
        }
        // `ESC ] 777 ; notify ; title ; body BEL` (urxvt, Ghostty, foot).
        terminal.registerOscHandler(code: 777) { [weak self] data in
            let parts = String(decoding: data, as: UTF8.self).split(separator: ";", omittingEmptySubsequences: false)
            guard parts.first == "notify" else { return }
            let message = parts.dropFirst().filter { !$0.isEmpty }.joined(separator: ": ")
            self?.raiseAttention(message.isEmpty ? nil : message)
        }
    }

    override func bell(source: Terminal) {
        super.bell(source: source)
        raiseAttention(nil)
    }

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard !isFrozen else {
            NSSound.beep()
            return
        }
        super.send(source: source, data: data)
        lastInputAt = Date()
        onUserInput?()
    }

    nonisolated private func deliver(_ event: ShellEvent) {
        Task { @MainActor [weak self] in
            self?.onShellEvent?(event)
        }
    }

    /// Parser callbacks are not actor-annotated; hop to the main actor, which also keeps
    /// UI updates off the parser's stack.
    nonisolated private func raiseAttention(_ message: String?) {
        Task { @MainActor [weak self] in
            self?.onAttention?(message)
        }
    }

    // MARK: Commands

    /// Opens SwiftTerm's find bar, or moves to the next / previous match.
    func find(_ action: NSFindPanelAction) {
        let item = NSMenuItem()
        item.tag = Int(action.rawValue)
        performFindPanelAction(item)
    }

    /// ⌘K: drop the scrollback and let the shell redraw its prompt, like Terminal.app.
    func clearHistory() {
        clearScrollback()
        // The screen changed without output arriving; the cached text is gone with the scrollback.
        cachedScreen = nil
        send(txt: "\u{0C}")
    }

    /// Scrolls to the previous or next prompt marked by the shell (OSC 133).
    func jumpToPrompt(forward: Bool) {
        let terminal = getTerminal()
        let top = terminal.buffer.yDisp
        let rows: AnySequence<Int> = forward
            ? AnySequence((top + 1)..<(top + 1 + 50_000))
            : AnySequence(stride(from: top - 1, through: 0, by: -1))
        for row in rows where !terminal.semanticPromptMarks(at: row).isEmpty {
            scrollTo(row: row)
            return
        }
        if forward { scrollTo(row: Int.max) }
    }

    // MARK: Dropping files

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            ? .copy : []
    }

    /// Dropped files are typed as shell-escaped paths, like Terminal.app does.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty
        else { return false }
        send(txt: urls.map { Shell.escape($0.path) }.joined(separator: " ") + " ")
        window?.makeFirstResponder(self)
        return true
    }
}
