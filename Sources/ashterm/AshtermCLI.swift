import AshCore
import Darwin
import Foundation

let help = """
ashterm — debug CLI for the ashTerm core

USAGE:
  ashterm ps [--here] [--tty NAME] [--watch [SECONDS]]
      Processes grouped by terminal session, with CPU, memory, ports and git.
      --here     only the session this command runs in
      --tty      only the given tty, e.g. ttys009
      --watch    redraw every N seconds (default 2)
  ashterm tree [PID]
      Process subtree of PID (default: the calling shell).
  ashterm git [PATH]
      Git status of PATH (default: current directory).
  ashterm agents
      Running Claude Code instances with status, tokens and estimated cost.
  ashterm projects [ROOT]
      Projects under ROOT (default ~/Sites): Claude, other agents, git; grouping folders.
  ashterm services
      Local services of the project in the current folder, as in its Services tab.
  ashterm services add NAME "COMMAND" [--folder PATH] [--port N]
      List a service, or update the one with that name. The user starts it in ashTerm.
  ashterm services remove NAME
      Take a service off the list.

Inside an ashTerm session:
  ashterm notify MESSAGE        macOS notification, session marked as waiting for you
  ashterm name [NAME]           name this session in the sidebar (empty: back to folder name)
  ashterm run [--split] COMMAND run COMMAND in a new tab (or a pane next to this one)

For agents of a project room:
  ashterm team                  who is in your room, its lead, and whom you may write to
  ashterm rooms                 rooms of every project, with their leads
  ashterm msg NAME TEXT         message another agent (other rooms: lead to lead only)
                                NAME "user" writes to you in the project chat
                                NAME PROJECT/AGENT writes to a lead of another project
  ashterm inbox [--all]         read new mail, or all of it
  ashterm vote NAME             vote for the room lead during an election
  ashterm status TEXT           the lead sets the project status shown on the dashboard
  ashterm launch                what the lead may start here, if the user allows it
  ashterm pause NAME            pause an agent in your room (authorized lead)
  ashterm resume NAME           resume an agent in your room (authorized lead)
  ashterm launch NAME           start a closed agent of your room (lead)
  ashterm launch --new ROLE [PROGRAM]   add an agent to your room and start it (lead)
  ashterm memory                decisions, requirements, problems and results the user shared
  ashterm memory add decision|requirement|problem|result TEXT
                                suggest an entry; agents see it once the user shares it
  ashterm tasks                 your tasks of the project
  ashterm tasks ID              a task in detail (managers and leads also see whom it can go to)
  ashterm tasks ID assign NAME|-      assign an agent, or nobody (managers and leads)
  ashterm tasks ID room ROOM_ID|-     move to a room, or to none (managers and leads)
  ashterm tasks ID status todo|inProgress|blocked|done
  ashterm tasks ID title TEXT   change the title
  ashterm tasks ID description TEXT   change the description
  ashterm tasks ID result TEXT        record the result, or "" to clear
  ashterm tasks ID rework TEXT        reopen a completed task with requested changes
  ashterm tasks ID child JSON         split off a subtask (managers and leads): goal, roleID, acceptance;
                                      optional paths, context, constraints, dependencyIDs, checks
  ashterm tasks ID report JSON        record result; optional changedFiles, checks, errors, blockers
"""

// MARK: - Output helpers

let useColor = isatty(STDOUT_FILENO) != 0
let home = FileManager.default.homeDirectoryForCurrentUser.path

func style(_ text: String, _ code: String) -> String {
    useColor ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text
}

func terminalWidth() -> Int {
    var size = winsize()
    guard ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0 else { return 120 }
    return Int(size.ws_col)
}

func abbreviate(_ path: String) -> String {
    path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
}

func formatBytes(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
}

func formatPorts(_ ports: [ListeningPort]) -> String {
    Array(Set(ports.map(\.port))).sorted().map { ":\($0)" }.joined(separator: " ")
}

func truncate(_ text: String, to width: Int) -> String {
    guard width > 1 else { return "" }
    return text.count <= width ? text : String(text.prefix(width - 1)) + "…"
}

func pad(_ text: String, to width: Int) -> String {
    text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
}

func commandLabel(_ process: ProcessRecord) -> String {
    guard let arguments = process.arguments, arguments.count > 1 else { return process.displayName }
    return ([process.displayName] + arguments.dropFirst().map(abbreviate)).joined(separator: " ")
}

func gitSummary(_ status: GitStatus) -> String {
    var parts = ["⎇ " + (status.branch ?? "detached@" + (status.headCommit?.prefix(7) ?? "?"))]
    if status.isLinkedWorktree { parts.append("(worktree)") }
    if status.ahead > 0 { parts.append("↑\(status.ahead)") }
    if status.behind > 0 { parts.append("↓\(status.behind)") }
    if status.staged > 0 { parts.append("+\(status.staged)") }
    if status.modified > 0 { parts.append("~\(status.modified)") }
    if status.untracked > 0 { parts.append("?\(status.untracked)") }
    if status.conflicted > 0 { parts.append("!\(status.conflicted)") }
    return parts.joined(separator: " ")
}

// MARK: - Rendering

struct Renderer {
    let tree: ProcessTree
    let width = terminalWidth()
    private var gitCache: [String: GitStatus?] = [:]

    init(tree: ProcessTree) {
        self.tree = tree
    }

    mutating func git(for directory: String?) -> GitStatus? {
        guard let directory else { return nil }
        if let cached = gitCache[directory] { return cached }
        let status = GitInspector.status(at: directory)
        gitCache[directory] = status
        return status
    }

    mutating func render(_ group: SessionGroup) -> String {
        var header = [style(group.key.description, "1")]
        let directory = group.shell?.workingDirectory
        if let directory { header.append(abbreviate(directory)) }
        if let status = git(for: directory) { header.append(style(gitSummary(status), "33")) }
        header.append("\(group.processes.count) proc")
        header.append(String(format: "CPU %.1f%%", group.cpuPercent))
        header.append("MEM " + formatBytes(group.footprintBytes))
        let ports = formatPorts(group.listeningPorts)
        if !ports.isEmpty { header.append(style(ports, "36")) }

        var lines = [header.joined(separator: " · ")]
        let members = Set(group.processes.map(\.pid))
        for (index, root) in group.roots.enumerated() {
            lines += renderSubtree(root, prefix: "", isLast: index == group.roots.count - 1, members: members)
        }
        return lines.joined(separator: "\n")
    }

    func renderSubtree(_ process: ProcessRecord, prefix: String, isLast: Bool, members: Set<Int32>?) -> [String] {
        let branch = prefix + (isLast ? "└─ " : "├─ ")
        let classification = ProcessClassifier.classify(process)

        let metrics = [
            process.cpuPercent.map { String(format: "%5.1f%%", $0) } ?? "     –",
            process.usage.map { formatBytes($0.footprintBytes) } ?? "–",
        ]
        var right = pad(metrics[0], to: 7) + pad(metrics[1], to: 10) + pad(String(process.pid), to: 7)
        let ports = formatPorts(process.listeningPorts)
        if !ports.isEmpty { right += " " + ports }

        let labelWidth = max(20, width - right.count - 2)
        var tag = ""
        switch classification.kind {
        case .agent: tag = " [\(classification.label ?? "agent")]"
        case .mcpServer: tag = " [MCP]"
        case .devServer: tag = " [dev]"
        case .build: tag = " [build]"
        case .shell, .other: break
        }
        let label = truncate(branch + commandLabel(process), to: labelWidth - tag.count) + tag
        var line = pad(label, to: labelWidth) + "  " + right
        switch classification.kind {
        case .agent: line = style(line, "1;35")
        case .mcpServer: line = style(line, "34")
        case .devServer: line = style(line, "36")
        default: break
        }

        let children = tree.children(of: process.pid).filter { members?.contains($0.pid) ?? true }
        let childPrefix = prefix + (isLast ? "   " : "│  ")
        var lines = [line]
        for (index, child) in children.enumerated() {
            lines += renderSubtree(child, prefix: childPrefix, isLast: index == children.count - 1, members: members)
        }
        return lines
    }
}

// MARK: - Commands

/// Two snapshots half a second apart, so CPU % is meaningful.
func sampledTree(using collector: inout ProcessCollector, warmUp: Bool) -> ProcessTree {
    if warmUp {
        _ = collector.snapshot()
        Thread.sleep(forTimeInterval: 0.5)
    }
    return ProcessTree(collector.snapshot())
}

func ps(_ arguments: [String]) {
    var onlyHere = false
    var onlyTTY: String?
    var watchInterval: Double?
    var iterator = arguments.makeIterator()
    while let argument = iterator.next() {
        switch argument {
        case "--here": onlyHere = true
        case "--tty": onlyTTY = iterator.next()
        case "--watch":
            watchInterval = 2
            if let next = iterator.next() {
                guard let seconds = Double(next) else { fail("--watch expects seconds, got \(next)") }
                watchInterval = seconds
            }
        default: fail("unknown option \(argument)")
        }
    }

    var collector = ProcessCollector()
    var first = true
    repeat {
        let tree = sampledTree(using: &collector, warmUp: first)
        first = false
        let hereKey = onlyHere ? SessionResolver.key(for: getpid(), in: tree) : nil
        let groups = SessionResolver.groups(in: tree).filter { group in
            if onlyHere, group.key != hereKey { return false }
            if let onlyTTY, group.key != .tty(onlyTTY) { return false }
            return true
        }

        var renderer = Renderer(tree: tree)
        let output = groups.map { renderer.render($0) }.joined(separator: "\n\n")
        if watchInterval != nil { print("\u{1B}[H\u{1B}[2J", terminator: "") }
        print(output.isEmpty ? "No matching sessions." : output)
        if let watchInterval { Thread.sleep(forTimeInterval: max(watchInterval - 0.5, 0.1)) }
    } while watchInterval != nil
}

func treeCommand(_ arguments: [String]) {
    var collector = ProcessCollector()
    let tree = sampledTree(using: &collector, warmUp: true)
    let pid: Int32
    if let argument = arguments.first {
        guard let value = Int32(argument) else { fail("PID must be a number, got \(argument)") }
        pid = value
    } else {
        pid = getppid()
    }
    guard let root = tree[pid] else { fail("no process with PID \(pid)") }
    let renderer = Renderer(tree: tree)
    print(renderer.renderSubtree(root, prefix: "", isLast: true, members: nil).joined(separator: "\n"))
}

func gitCommand(_ arguments: [String]) {
    let path = arguments.first ?? FileManager.default.currentDirectoryPath
    guard let status = GitInspector.status(at: path) else { fail("\(path) is not inside a git work tree") }
    print(abbreviate(status.repositoryRoot))
    print(gitSummary(status))
    if let upstream = status.upstream { print("upstream: \(upstream)") }
}

func agentsCommand() {
    var collector = ProcessCollector(options: [.arguments, .paths])
    let tree = ProcessTree(collector.snapshot())
    let agents = tree.processes.values
        .filter { ProcessClassifier.classify($0).label == "Claude Code" }
        .sorted { $0.pid < $1.pid }
    guard !agents.isEmpty else { return print("No Claude Code instances running.") }

    for process in agents {
        let config = ClaudeCode.configDirectory(environment: process.environment)
        guard let info = ClaudeCode.sessionInfo(pid: process.pid, configDirectory: config) else {
            print("PID \(process.pid): no session file")
            continue
        }
        print(style("Claude Code", "1;35") + " PID \(process.pid) · \(info.name ?? info.sessionID) · \(info.status ?? "?")")
        print("  " + abbreviate(info.workingDirectory ?? "?") + " · v\(info.version ?? "?")")
        guard let url = ClaudeCode.transcriptURL(for: info, configDirectory: config) else {
            print("  transcript not found")
            continue
        }
        var reader = ClaudeTranscriptReader(url: url)
        reader.update()
        let summary = reader.summary
        let usage = summary.usage
        print("  \(summary.model ?? "?") · \(summary.requestCount) requests · stop: \(summary.lastStopReason ?? "-")")
        print("  tokens: in \(usage.input) · out \(usage.output) · cache read \(usage.cacheRead) · cache write \(usage.cacheWrite)")
        if let fraction = summary.contextFraction {
            print(String(format: "  context: %d tokens (%.0f%%)", summary.contextTokens, fraction * 100))
        }
        let billing = ClaudeBilling.detect(environment: ProcessInfo.processInfo.environment,
                                         configDirectory: ClaudeCode.configDirectory(environment: ProcessInfo.processInfo.environment))
        if billing == .subscription {
            print("  subscription: no per-token cost")
            return
        }
        if billing == .local {
            print("  local model: no per-token cost")
            return
        }
        print(summary.costUSD.map { String(format: "  ≈ $%.2f at API prices", $0) } ?? "  cost: unknown model")
    }
}

func control(_ command: ControlRequest.Command, _ arguments: [String]) {
    guard let sid = ProcessInfo.processInfo.environment[SessionResolver.environmentKey], !sid.isEmpty else {
        fail("run this inside an ashTerm session")
    }
    var arguments = arguments
    var split = false
    if command == .run, arguments.first == "--split" {
        split = true
        arguments.removeFirst()
    }
    let text = arguments.joined(separator: " ")
    if command != .name, text.isEmpty { fail("missing text\n\n\(help)") }
    let request = ControlRequest(sessionID: sid, command: command, text: text,
                                 directory: FileManager.default.currentDirectoryPath, split: split)
    do {
        let response = try ControlSocket.send(request)
        guard response.ok else { fail(response.message ?? "ashTerm refused the request") }
    } catch {
        fail(String(describing: error))
    }
}

/// `ashterm memory` and `ashterm memory add KIND TEXT`.
func memoryCommand(_ arguments: [String]) {
    if arguments.isEmpty { return room(.memory, []) }
    guard arguments[0] == "add", arguments.count >= 2 else {
        fail("usage: ashterm memory [add decision|requirement|problem|result TEXT]")
    }
    room(.memory, Array(arguments.dropFirst(2)), target: arguments[1])
}

/// Commands of a room agent; the app checks who is asking and answers with text.
func room(_ command: ControlRequest.Command, _ arguments: [String], target: String? = nil) {
    guard let sid = ProcessInfo.processInfo.environment[SessionResolver.environmentKey], !sid.isEmpty else {
        fail("run this inside an ashTerm session")
    }
    var arguments = arguments
    var target = target
    if command == .msg || command == .vote {
        guard !arguments.isEmpty else { fail("missing agent name\n\n\(help)") }
        target = arguments.removeFirst()
    }
    let text = arguments.joined(separator: " ")
    if command == .msg || command == .status || (command == .memory && target != nil), text.isEmpty { fail("missing text\n\n\(help)") }
    let request = ControlRequest(sessionID: sid, command: command, text: text, directory: nil, target: target)
    do {
        let response = try ControlSocket.send(request)
        guard response.ok else { fail(response.message ?? "ashTerm refused the request") }
        if let message = response.message { print(message) }
    } catch {
        fail(String(describing: error))
    }
}

/// `ashterm tasks …`: the words after `tasks` go to the app as a JSON array.
func tasksCommand(_ arguments: [String]) {
    guard let sid = ProcessInfo.processInfo.environment[SessionResolver.environmentKey], !sid.isEmpty else {
        fail("run this inside an ashTerm session")
    }
    guard let data = try? JSONEncoder().encode(arguments), let text = String(data: data, encoding: .utf8) else {
        fail("cannot read the arguments")
    }
    let request = ControlRequest(sessionID: sid, command: .tasks, text: text, directory: nil)
    do {
        let response = try ControlSocket.send(request)
        guard response.ok else { fail(response.message ?? "ashTerm refused the request") }
        if let message = response.message { print(message) }
    } catch {
        fail(String(describing: error))
    }
}

/// Status line of agents started from ashTerm: keeps the rate limits for the dashboard and
/// hands the same input to the user's own status line, whose output is shown as before.
func statusLine() {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    try? UsageLimits.parse(statusInput: input)?.save()
    let object = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any]
    let workspace = object?["workspace"] as? [String: Any]
    let project = workspace?["project_dir"] as? String ?? object?["cwd"] as? String
    let config = ClaudeCode.configDirectory(environment: ProcessInfo.processInfo.environment)
    guard let command = UsageLimits.userStatusCommand(projectDirectory: project, configDirectory: config) else { return }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    let pipe = Pipe()
    process.standardInput = pipe
    // Its output goes straight to ours.
    guard (try? process.run()) != nil else { return }
    signal(SIGPIPE, SIG_IGN)
    try? pipe.fileHandleForWriting.write(contentsOf: input)
    try? pipe.fileHandleForWriting.close()
    process.waitUntilExit()
}

func projectsCommand(_ arguments: [String]) {
    let root = URL(fileURLWithPath: ((arguments.first ?? "~/Sites") as NSString).expandingTildeInPath)
    let claude = ClaudeCode.configDirectory(environment: ProcessInfo.processInfo.environment).appendingPathComponent("projects")
    func describe(_ markers: ProjectMarkers) -> String {
        var parts: [String] = []
        if markers.contains(.claudeMD) { parts.append("CLAUDE.md") }
        if markers.contains(.claudeSettings) { parts.append(".claude") }
        if markers.contains(.claudeHistory) { parts.append("claude-history") }
        if markers.contains(.otherAgents) { parts.append("agents") }
        if markers.contains(.git) { parts.append("git") }
        if markers.contains(.manifest) { parts.append("manifest") }
        return parts.joined(separator: ", ")
    }
    func print(_ nodes: [ProjectNode], indent: String) {
        for node in nodes {
            switch node.kind {
            case .group:
                Swift.print(indent + style("▸ " + node.name, "1") + "  (\(node.projectCount))")
                print(node.children, indent: indent + "   ")
            case .project(let markers):
                let name = markers.isClaudeProject ? style(node.name, "35") : node.name
                let used = node.lastClaudeUse.map { "  claude: " + $0.formatted(.relative(presentation: .named)) } ?? ""
                Swift.print(indent + "• " + name + "  [" + describe(markers) + "]" + used)
            }
        }
    }
    let nodes = ProjectScanner.scan(root: root, claudeProjects: claude)
    print(nodes, indent: "")
}

/// `ashterm service add NAME` adds services/NAME to the project in the current folder;
/// `ashterm layout [web server database docs scripts app]` creates the missing folders of a project.
func layoutCommand(_ command: String, _ arguments: [String]) {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    do {
        if command == "service" {
            guard arguments.first == "add", arguments.count >= 2 else { fail("usage: ashterm service add NAME") }
            Swift.print("created " + (try ProjectLayout.addService(named: arguments[1], at: root)))
        } else {
            let areas = try arguments.map { name -> ProjectArea in
                guard let area = ProjectArea(rawValue: name) else {
                    fail("unknown area \(name); use " + ProjectArea.allCases.map(\.rawValue).joined(separator: ", "))
                }
                return area
            }
            let created = try ProjectLayout.scaffold(at: root, areas: areas)
            Swift.print(created.isEmpty ? "nothing to create" : created.map { "created " + $0 }.joined(separator: "\n"))
        }
    } catch {
        fail("\(error)")
    }
}

/// `ashterm services …` for the project the current folder belongs to.
func servicesCommand(_ arguments: [String]) {
    do {
        let project = ServiceCommand.project(containing: FileManager.default.currentDirectoryPath)
        Swift.print(try ServiceCommand(arguments: arguments).run(project: project))
    } catch {
        fail(error.localizedDescription)
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("ashterm: \(message)\n".utf8))
    exit(1)
}

// MARK: - Entry point

@main
enum AshtermCLI {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments.first {
        case "statusline": statusLine()
        case "msg": room(.msg, Array(arguments.dropFirst()))
        case "team": room(.team, [])
        case "rooms": room(.rooms, [])
        case "inbox": room(.inbox, Array(arguments.dropFirst()))
        case "vote": room(.vote, Array(arguments.dropFirst()))
        case "status": room(.status, Array(arguments.dropFirst()))
        case "pause", "resume":
            guard arguments.count == 2 else { fail("usage: ashterm pause|resume NAME") }
            room(arguments[0] == "pause" ? .pause : .resume, Array(arguments.dropFirst()))
        case "launch": room(.launch, Array(arguments.dropFirst()))
        case "memory": memoryCommand(Array(arguments.dropFirst()))
        case "tasks": tasksCommand(Array(arguments.dropFirst()))
        case "ps": ps(Array(arguments.dropFirst()))
        case "tree": treeCommand(Array(arguments.dropFirst()))
        case "git": gitCommand(Array(arguments.dropFirst()))
        case "agents": agentsCommand()
        case "projects": projectsCommand(Array(arguments.dropFirst()))
        case "services": servicesCommand(Array(arguments.dropFirst()))
        case "service", "layout": layoutCommand(arguments[0], Array(arguments.dropFirst()))
        case "notify": control(.notify, Array(arguments.dropFirst()))
        case "name": control(.name, Array(arguments.dropFirst()))
        case "run": control(.run, Array(arguments.dropFirst()))
        case nil, "help", "-h", "--help": print(help)
        default: fail("unknown command \(arguments[0])\n\n\(help)")
        }
    }
}
