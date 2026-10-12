import AppKit
import SwiftTerm
import SwiftUI

/// Hosts a session's long-lived terminal view. The view outlives this representable:
/// switching sessions only moves it in and out of the hierarchy, the shell keeps running.
struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> TerminalContainerView {
        TerminalContainerView(terminal: session.terminalView)
    }

    func updateNSView(_ view: TerminalContainerView, context: Context) {
        view.apply(TerminalTheme(colorScheme))
    }
}

struct TerminalTheme {
    let background: NSColor
    let foreground: NSColor
    let caret: NSColor

    /// Close to Terminal.app's "Basic" profile, which follows the system appearance.
    init(_ scheme: ColorScheme) {
        switch scheme {
        case .dark:
            background = NSColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1)
            foreground = NSColor(srgbRed: 0.90, green: 0.90, blue: 0.90, alpha: 1)
        default:
            background = .white
            foreground = NSColor(srgbRed: 0.10, green: 0.10, blue: 0.10, alpha: 1)
        }
        caret = .controlAccentColor
    }
}

final class TerminalContainerView: NSView {
    private static let padding: CGFloat = 8
    let terminal: LocalProcessTerminalView

    init(terminal: LocalProcessTerminalView) {
        self.terminal = terminal
        super.init(frame: .zero)
        wantsLayer = true
        terminal.removeFromSuperview()
        terminal.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminal)
        NSLayoutConstraint.activate([
            terminal.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.padding),
            terminal.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.padding),
            terminal.topAnchor.constraint(equalTo: topAnchor, constant: Self.padding),
            terminal.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.padding),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        // Give keyboard focus to the terminal whenever its session is shown.
        Task { @MainActor in
            self.window?.makeFirstResponder(self.terminal)
        }
    }

    func apply(_ theme: TerminalTheme) {
        layer?.backgroundColor = theme.background.cgColor
        if terminal.nativeBackgroundColor != theme.background {
            terminal.nativeBackgroundColor = theme.background
            terminal.nativeForegroundColor = theme.foreground
            terminal.caretColor = theme.caret
        }
    }
}
