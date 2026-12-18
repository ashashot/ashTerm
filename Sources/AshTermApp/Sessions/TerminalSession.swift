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
    /// The tab this pane belongs to: the ID of the tab's first pane.
    var tabID: String
    let startedAt = Date()

    /// Title set by the running program through OSC 0/2, if any.
    var terminalTitle: String?
    /// Columns × rows of the terminal grid, for the status bar; nil until the first layout.
    var gridSize: GridSize?

    struct GridSize: Equatable {
        let columns: Int
        let rows: Int
    }
    /// Set with `ashterm name`; replaces the folder name in the UI.
    var customName: String?
    /// Last known working directory of the shell.
    var workingDirectory: String
    private(set) var shellPID: Int32?
    private(set) var isRunning = false
    var summary = SessionSummary()

    // Don't reuse an idle sample while Return is pending or the agent is starting its turn.
    @ObservationIgnored private var pendingReturns = 0
    @ObservationIgnored private var lastReturn: ContinuousClock.Instant?
    @ObservationIgnored private var idleCheckAt: ContinuousClock.Instant?
    var canReceiveNotice: Bool {
        guard isRunning, !isFrozen, pendingReturns == 0, let idleCheckAt else { return false }
        return idleCheckAt.duration(to: .now) < .seconds(2)
    }
    /// What an agent that reports no status (Codex, Gemini CLI, Antigravity CLI) seems to be doing.
    private(set) var guessedActivity: AgentActivity?
    /// Every process of the session is stopped: its room agent is paused.
    var isFrozen = false {
        didSet { terminalView.isFrozen = isFrozen }
    }
    @ObservationIgnored var frozenProcesses: [ProcessIdentity] = []
    @ObservationIgnored var shellIsStopped = false
    /// Set when a program rang the bell or sent a notification; cleared when the user types.
    private(set) var attention: Attention?
    /// Every agent seen in this session, including ones that already exited, so totals
    /// survive restarting `claude`. Keyed by the agent's own session ID.
    private(set) var agentHistory: [String: AgentInfo] = [:]
    /// Processes started in this session, including ones gone before any snapshot saw them.
    /// Newest last, at most `spawnLimit`.
    private(set) var spawned: [SpawnedProcess] = []
    static let spawnLimit = 60

    /// Last two minutes of session totals, one sample per monitor tick.
    private(set) var history: [ResourceSample] = []

    static let historyCapacity = 120

    @ObservationIgnored let terminalView: AshTerminalView
    @ObservationIgnored var onExit: ((TerminalSession) -> Void)?
    /// Called when `attention` is raised or an agent changes activity, for notifications.
    @ObservationIgnored var onEvent: ((TerminalSession, SessionEvent) -> Void)?
    @ObservationIgnored var onFocus: ((TerminalSession) -> Void)?
    /// Queued for the shell's first prompt, e.g. `claude` for a quick-launched agent.
    @ObservationIgnored private var initialCommand: String?
    @ObservationIgnored private var startupInput: String?
    private static let startupCommandKey = "ASHTERM_STARTUP_COMMAND"
    @ObservationIgnored private var delegateProxy: DelegateProxy?

    init(workingDirectory: String, initialCommand: String? = nil) {
        id = Self.makeID()
        tabID = id
        self.workingDirectory = workingDirectory
        self.initialCommand = initialCommand
        terminalView = AshTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        terminalView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        terminalView.optionAsMetaKey = false  // Terminal.app default: Option types special characters.
        let proxy = DelegateProxy(session: self)
        delegateProxy = proxy
        terminalView.processDelegate = proxy
        terminalView.onAttention = { [weak self] message in self?.raiseAttention(message) }
        terminalView.onUserInput = { [weak self] in self?.clearAttention() }
        terminalView.onShellEvent = { [weak self] event in self?.handle(event) }
        terminalView.onFocus = { [weak self] in
            guard let self else { return }
            self.onFocus?(self)
        }
    }

    struct Attention: Equatable {
        let message: String?
        let raisedAt: Date
    }

    /// Totals over every agent this session has run.
    var agentUsage: TokenUsage { agentHistory.values.reduce(TokenUsage()) { $0 + $1.usage } }
    /// Whether any of the session's agents is paid per token; only then is a cost worth showing.
    var billsByAPI: Bool { agentHistory.values.contains { $0.billing == .api } }
    var agentCostUSD: Double? {
        agentHistory.values.filter { $0.billing == .api }.reduce(Double?(0)) { total, agent in
            guard let total, let cost = agent.costUSD else { return nil }
            return total + cost
        }
    }

    /// What the sidebar should flag, most urgent first.
    var status: SessionStatus? {
        if attention != nil { return .needsAttention }
        let live = summary.agentInfos
        if live.contains(where: { $0.activity == .waitingForInput }) { return .waitingForInput }
        if live.contains(where: { $0.activity == .working }) { return .working }
        switch guessedActivity {
        case .waitingForInput: return .waitingForInput
        case .working: return .working
        default: return nil
        }
    }

    func runCommand(_ command: String) {
        guard !isFrozen else { return }
        terminalView.send(txt: command + "\r")
    }

    /// Types a line into the program in the session and presses Return separately: a text ending
    /// in a newline that arrives at once is taken for a paste and not sent.
    func submit(_ text: String) {
        guard !isFrozen else { return }
        idleCheckAt = nil
        pendingReturns += 1
        terminalView.send(txt: text)
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            pendingReturns -= 1
            lastReturn = .now
            terminalView.send(txt: "\r")
        }
    }

    /// Sends keys as they are, without Return: an answer to a menu, such as Escape or `y`.
    func press(_ keys: String) {
        guard !isFrozen else { return }
        terminalView.send(txt: keys)
    }

    private func handle(_ event: ShellEvent) {
        if case .ready(let date) = event {
            promptReadyAt = date
            return
        }
        if case .directoryChanged(let path) = event { workingDirectory = path }
        if case .commandStarted(let command) = event, let startupInput, let initialCommand {
            self.startupInput = nil
            self.initialCommand = nil
            if command == startupInput {
                onEvent?(self, .shell(.commandStarted(initialCommand)))
                return
            }
        }
        onEvent?(self, .shell(event))
    }

    /// `ashterm notify`: an explicit request from inside the session, so no "is anything running" check.
    func notify(_ message: String) {
        attention = Attention(message: message, raisedAt: Date())
        onEvent?(self, .attention(message))
    }

    private func raiseAttention(_ message: String?) {
        // Only interesting while something runs; a bell at an empty prompt is just a typo.
        guard !summary.jobs.isEmpty else { return }
        // Programs often send a notification and ring the bell together; keep the text and
        // notify once.
        if let current = attention, Date().timeIntervalSince(current.raisedAt) < 2 {
            if current.message == nil, let message { attention = Attention(message: message, raisedAt: current.raisedAt) }
            return
        }
        attention = Attention(message: message, raisedAt: Date())
        onEvent?(self, .attention(message))
    }

    private func clearAttention() {
        if attention != nil { attention = nil }
    }

    var displayName: String {
        if let customName, !customName.isEmpty { return customName }
        let directory = summary.workingDirectory ?? workingDirectory
        if directory == NSHomeDirectory() { return "~" }
        return URL(fileURLWithPath: directory).lastPathComponent
    }

    func start() {
        let shell = Self.loginShell()
        let shellName = URL(fileURLWithPath: shell).lastPathComponent
        var environment = environment()
        if let initialCommand, initialCommand.utf8.count >= 1024 {
            // macOS can discard bytes beyond 1023 before the shell starts editing its
            // first line. Send a short command that expands the full text inside the shell.
            let key = Self.startupCommandKey
            environment[key] = initialCommand
            let unset: String
            switch shellName {
            case "fish": unset = "set -e"
            case "csh", "tcsh": unset = "unsetenv"
            default: unset = "unset"
            }
            startupInput = "eval '\(unset) \(key);' \"$\(key)\""
        }
        terminalView.startProcess(
            executable: shell,
            args: [],
            environment: environment.map { "\($0.key)=\($0.value)" },
            // A leading dash makes it a login shell, like Terminal.app does.
            execName: "-" + shellName,
            currentDirectory: workingDirectory
        )
        let pid = terminalView.process.shellPid
        shellPID = pid > 0 ? pid : nil
        isRunning = shellPID != nil
        if let input = startupInput ?? initialCommand, isRunning {
            runCommand(input)
            if startupInput == nil { initialCommand = nil }
        }
    }

    /// Hangs up the shell, which forwards SIGHUP to its jobs. An interactive zsh ignores
    /// SIGTERM, so this is how the shell itself gets told to quit.
    func hangUp() {
        guard isRunning, let shellPID else { return }
        kill(shellPID, SIGHUP)
    }

    /// When the shell first reported in (its first prompt). Processes before that are the
    /// user's dotfiles loading, not commands.
    @ObservationIgnored private var promptReadyAt: Date? {
        didSet {
            // Replay what arrived before the stamp, now that it can be judged.
            let pending = pendingSpawns
            pendingSpawns = []
            pending.forEach(recordSpawn)
        }
    }
    @ObservationIgnored private var pendingSpawns: [SpawnedProcess] = []

    func recordSpawn(_ process: SpawnedProcess) {
        if let promptReadyAt {
            guard process.identity.startTime >= promptReadyAt else { return }
        } else if Date().timeIntervalSince(startedAt) < 5 {
            // The ready event can arrive after processes it should exclude; hold them back.
            pendingSpawns.append(process)
            return
        }
        guard !Self.isIntegrationNoise(process, shellPID: shellPID) else { return }
        if process.exitedAt != nil { onEvent?(self, .processExited(process)) }
        if let index = spawned.lastIndex(where: { $0.identity == process.identity }) {
            spawned[index] = process
        } else {
            spawned.append(process)
            if spawned.count > Self.spawnLimit { spawned.removeFirst(spawned.count - Self.spawnLimit) }
        }
    }

    /// Our own zsh hooks run `base64` and `tr` for every command, and `$(…)` forks a copy of
    /// the shell; none of that is something the user started.
    private static func isIntegrationNoise(_ process: SpawnedProcess, shellPID: Int32?) -> Bool {
        // The hooks pipe through base64 and tr inside `$(…)`, so never as direct shell children.
        if process.parent != shellPID, ["base64", "tr"].contains(process.name) { return true }
        // Copies of the shell that never ran anything else (subshells, pipeline stages of
        // builtins) still carry the bare shell command line; `zsh -c …` typed by the user does not.
        let shells: Set<String> = ["zsh", "-zsh", "bash", "-bash", "sh"]
        if shells.contains(process.name), !process.command.contains(" ") { return true }
        return false
    }

    func record(_ summary: SessionSummary, sampledAt: ContinuousClock.Instant) {
        // A sample begun before Return may still describe the previous idle prompt.
        if pendingReturns == 0, lastReturn.map({ sampledAt >= $0.advanced(by: .milliseconds(300)) }) ?? true {
            idleCheckAt = .now
        }
        let previous = Dictionary(self.summary.agentInfos.map { ($0.agentSessionID, $0.activity) }, uniquingKeysWith: { a, _ in a })
        if summary != self.summary { self.summary = summary }
        for agent in summary.agentInfos {
            if agentHistory[agent.agentSessionID] != agent { agentHistory[agent.agentSessionID] = agent }
            if previous[agent.agentSessionID] == .working, agent.activity == .waitingForInput {
                onEvent?(self, .agentFinishedTurn(agent))
            }
        }
        let guessed = guessActivity()
        if guessed != guessedActivity { guessedActivity = guessed }
        let sample = ResourceSample(
            sequence: (history.last?.sequence ?? -1) + 1,
            cpuPercent: summary.cpuPercent,
            footprintBytes: summary.footprintBytes
        )
        history.append(sample)
        if history.count > Self.historyCapacity { history.removeFirst(history.count - Self.historyCapacity) }
    }

    private(set) var geminiQuota: SidebarQuota?
    @ObservationIgnored private var lastGeminiReading: Date?

    private func guessActivity() -> AgentActivity? {
        guard summary.agentInfos.isEmpty,
              summary.agents.contains(where: { ["Codex", "Gemini CLI", "Antigravity CLI"].contains($0.label) }) else { return nil }
        let now = Date()
        let screen = terminalView.screenText
        if summary.agents.contains(where: { $0.label == "Gemini CLI" }),
           lastGeminiReading != terminalView.lastOutputAt {
            lastGeminiReading = terminalView.lastOutputAt
            // A previous /stats block may remain visible through many redraws.
            if let reading = SidebarQuota.gemini(screen: screen, at: terminalView.lastOutputAt),
               reading.windows.first?.used != geminiQuota?.windows.first?.used
                || reading.remainingDuration != geminiQuota?.remainingDuration {
                geminiQuota = reading
            }
        }
        let waiting = IdleHeuristic.isWaiting(screen: screen,
                                              sinceOutput: now.timeIntervalSince(terminalView.lastOutputAt),
                                              sinceInput: now.timeIntervalSince(terminalView.lastInputAt))
        return waiting ? .waitingForInput : .working
    }

    fileprivate func processDidExit() {
        isRunning = false
        onExit?(self)
    }

    private func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        // Variables that describe whoever launched ashTerm, not the new session.
        for key in ["TERM_SESSION_ID", "SHLVL", "PWD", "OLDPWD", "ITERM_SESSION_ID", "ITERM_PROFILE",
                    "TMUX", "TMUX_PANE", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "ASHTERM_INITIAL_COMMAND",
                    "ASHTERM_ZDOTDIR_ORIG", "ASHTERM_INTEGRATION", Self.startupCommandKey] {
            environment.removeValue(forKey: key)
        }
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "ashTerm"
        environment["TERM_PROGRAM_VERSION"] = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        environment[SessionResolver.environmentKey] = id
        if let cli = Self.cliDirectory {
            // `ashterm notify|name|run` inside the session.
            environment["PATH"] = cli + ":" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        }
        environment.merge(ShellIntegration.environment(shell: Self.loginShell(), current: environment)) { _, new in new }
        // Apps launched from Finder get no locale; without it zsh mangles non-ASCII input.
        if environment["LANG"] == nil, environment["LC_ALL"] == nil, environment["LC_CTYPE"] == nil {
            environment["LANG"] = "en_US.UTF-8"
        }
        return environment
    }

    /// Where the `ashterm` CLI lives: inside the app bundle, or next to a development build.
    nonisolated static let cliDirectory: String? = {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("bin"),
            Bundle.main.executableURL?.deletingLastPathComponent(),
        ].compactMap(\.self)
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.appendingPathComponent("ashterm").path) }?.path
    }()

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

enum SessionStatus: Equatable {
    case working
    case waitingForInput
    case needsAttention
}

enum SessionEvent {
    case attention(String?)
    case agentFinishedTurn(AgentInfo)
    case shell(ShellEvent)
    /// A process started in the session ended (after filtering out shell noise).
    case processExited(SpawnedProcess)
}

struct ResourceSample: Identifiable, Equatable {
    var id: Int { sequence }
    let sequence: Int
    let cpuPercent: Double
    let footprintBytes: UInt64
}

/// SwiftTerm's delegate protocol is not actor-annotated, but it is always called on the main queue.
@MainActor
private final class DelegateProxy: NSObject, @preconcurrency LocalProcessTerminalViewDelegate {
    weak var session: TerminalSession?

    init(session: TerminalSession) {
        self.session = session
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        let size = TerminalSession.GridSize(columns: newCols, rows: newRows)
        if session?.gridSize != size { session?.gridSize = size }
    }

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
