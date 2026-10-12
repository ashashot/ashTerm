import AppKit
import AshCore
import Foundation
import Observation
import SwiftTerm

/// One terminal tab: a shell in a pseudo-terminal plus what we know about it.
@MainActor @Observable
final class TerminalSession: Identifiable {
    /// Also exported to the shell as `ASHTERM_SID`.
    let id: String
    let startedAt = Date()

    /// Title set by the running program through OSC 0/2, if any.
    var terminalTitle: String?
    /// Last known working directory of the shell.
    var workingDirectory: String
    private(set) var shellPID: Int32?
    private(set) var isRunning = false
    var summary = SessionSummary()

    @ObservationIgnored let terminalView: LocalProcessTerminalView
    @ObservationIgnored var onExit: ((TerminalSession) -> Void)?
    @ObservationIgnored private var delegateProxy: DelegateProxy?

    init(workingDirectory: String) {
        id = Self.makeID()
        self.workingDirectory = workingDirectory
        terminalView = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        terminalView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        terminalView.optionAsMetaKey = false  // Terminal.app default: Option types special characters.
        let proxy = DelegateProxy(session: self)
        delegateProxy = proxy
        terminalView.processDelegate = proxy
    }

    var displayName: String {
        let directory = summary.workingDirectory ?? workingDirectory
        if directory == NSHomeDirectory() { return "~" }
        return URL(fileURLWithPath: directory).lastPathComponent
    }

    func start() {
        let shell = Self.loginShell()
        terminalView.startProcess(
            executable: shell,
            args: [],
            environment: environment().map { "\($0.key)=\($0.value)" },
            // A leading dash makes it a login shell, like Terminal.app does.
            execName: "-" + URL(fileURLWithPath: shell).lastPathComponent,
            currentDirectory: workingDirectory
        )
        let pid = terminalView.process.shellPid
        shellPID = pid > 0 ? pid : nil
        isRunning = shellPID != nil
    }

    /// Hangs up the shell, which forwards SIGHUP to its jobs — what closing a Terminal.app tab does.
    /// Killing everything the session started (including detached processes) comes with the inspector.
    func hangUp() {
        guard isRunning, let shellPID else { return }
        kill(shellPID, SIGHUP)
    }

    fileprivate func processDidExit() {
        isRunning = false
        onExit?(self)
    }

    private func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        // Variables that describe whoever launched ashTerm, not the new session.
        for key in ["TERM_SESSION_ID", "SHLVL", "PWD", "OLDPWD", "ITERM_SESSION_ID", "ITERM_PROFILE",
                    "TMUX", "TMUX_PANE", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"] {
            environment.removeValue(forKey: key)
        }
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "ashTerm"
        environment["TERM_PROGRAM_VERSION"] = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        environment[SessionResolver.environmentKey] = id
        // Apps launched from Finder get no locale; without it zsh mangles non-ASCII input.
        if environment["LANG"] == nil, environment["LC_ALL"] == nil, environment["LC_CTYPE"] == nil {
            environment["LANG"] = "en_US.UTF-8"
        }
        return environment
    }

    private static func loginShell() -> String {
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            let path = String(cString: shell)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return "/bin/zsh"
    }

    private static func makeID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
    }
}

/// SwiftTerm's delegate protocol is not actor-annotated, but it is always called on the main queue.
@MainActor
private final class DelegateProxy: NSObject, @preconcurrency LocalProcessTerminalViewDelegate {
    weak var session: TerminalSession?

    init(session: TerminalSession) {
        self.session = session
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        session?.terminalTitle = title.isEmpty ? nil : title
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory else { return }
        // OSC 7 sends a file:// URL.
        session?.workingDirectory = URL(string: directory)?.path ?? directory
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        session?.processDidExit()
    }
}
