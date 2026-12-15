import AppKit
import SwiftTerm
import SwiftUI

/// Hosts a session's long-lived terminal view. The view outlives this representable:
/// switching sessions only moves it in and out of the hierarchy, the shell keeps running.
struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession
    /// Whether this pane should hold keyboard focus.
    var isFocused = true
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(Preferences.themeID) private var themeID = ThemeLibrary.systemID
    @AppStorage(Preferences.fontName) private var fontName = TerminalProfile.systemFontName
    @AppStorage(Preferences.fontSize) private var fontSize = 13.0
    @AppStorage(Preferences.cursorShape) private var cursor = CursorShape.block
    @AppStorage(Preferences.cursorBlinks) private var cursorBlinks = true
    @AppStorage(Preferences.optionAsMeta) private var optionAsMeta = false

    func makeNSView(context: Context) -> TerminalContainerView {
        let view = TerminalContainerView(terminal: session.terminalView)
        view.wantsFocus = isFocused
        return view
    }

    func updateNSView(_ view: TerminalContainerView, context: Context) {
        let profile = TerminalProfile(themeID: themeID, fontName: fontName, fontSize: fontSize, cursor: cursor,
                                      cursorBlinks: cursorBlinks, optionAsMeta: optionAsMeta)
        view.apply(profile, palette: ThemeLibrary.palette(id: themeID, scheme: colorScheme))
        view.wantsFocus = isFocused
        if isFocused { view.focusTerminal() }
    }
}

final class TerminalContainerView: NSView {
    private static let padding = DesignTokens.Spacing.terminalInset
    let terminal: AshTerminalView

    init(terminal: AshTerminalView) {
        self.terminal = terminal
        super.init(frame: .zero)
        wantsLayer = true
        // Clicking a pane focuses it. The recognizer only watches; the terminal still gets the click.
        let click = NSClickGestureRecognizer(target: self, action: #selector(paneClicked))
        click.delaysPrimaryMouseButtonEvents = false
        addGestureRecognizer(click)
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

    var wantsFocus = true

    @objc private func paneClicked() {
        terminal.onFocus?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus { focusTerminal() }
    }

    /// Gives the terminal keyboard focus once it is in a window. Only the focused pane of a
    /// split asks, otherwise panes appearing together would steal focus from each other.
    func focusTerminal() {
        Task { @MainActor in
            guard let window = self.window, window.firstResponder !== self.terminal else { return }
            window.makeFirstResponder(self.terminal)
        }
    }

    private var applied: (TerminalProfile, TerminalPalette)?

    func apply(_ profile: TerminalProfile, palette: TerminalPalette) {
        if let applied, applied.0 == profile, applied.1 == palette { return }
        layer?.backgroundColor = palette.background.nsColor.cgColor
        terminal.nativeBackgroundColor = palette.background.nsColor
        terminal.nativeForegroundColor = palette.foreground.nsColor
        terminal.caretColor = palette.cursor?.nsColor ?? .controlAccentColor
        if let selection = palette.selection { terminal.selectedTextBackgroundColor = selection.nsColor }
        if palette.ansi != applied?.1.ansi || applied == nil {
            terminal.installColors(palette.ansi?.map(\.terminalColor) ?? Array(SwiftTerm.Color.xtermColors.prefix(16)))
        }
        if applied?.0.font != profile.font { terminal.font = profile.font }
        terminal.getTerminal().setCursorStyle(profile.cursor.style(blinking: profile.cursorBlinks))
        terminal.optionAsMetaKey = profile.optionAsMeta
        applied = (profile, palette)
    }
}
