import AppKit
import SwiftTerm

/// SwiftTerm's local-process view plus the signals ashTerm needs: programs asking for the
/// user's attention (bell, OSC 9 / OSC 777 notifications) and the user typing.
final class AshTerminalView: LocalProcessTerminalView {
    /// Called on the main thread with the notification text, if the program sent any.
    var onAttention: ((String?) -> Void)?
    var onUserInput: (() -> Void)?
    var onShellEvent: ((ShellEvent) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        registerNotificationHandlers()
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
        super.send(source: source, data: data)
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
}
