import Darwin
import Foundation
import Synchronization
import Testing
@testable import AshCore

// MARK: - Fixtures

private func process(
    _ pid: Int32, parent: Int32, name: String = "proc", tty: String? = nil, leader: Int32? = nil,
    arguments: [String]? = nil, environment: [String: String]? = nil, ports: [UInt16] = []
) -> ProcessRecord {
    ProcessRecord(
        pid: pid, ppid: parent, name: name, tty: tty, sessionLeader: leader, arguments: arguments, environment: environment,
        listeningPorts: ports.map { ListeningPort(port: $0, family: .ipv4) }
    )
}

// MARK: - Parsing

@Suite struct ProcessArgumentsTests {
    @Test func parsesArgumentsAndEnvironment() {
        var bytes = withUnsafeBytes(of: Int32(2)) { Array($0) }
        bytes += Array("/usr/bin/node".utf8) + [0, 0, 0]
        for string in ["node", "server.js", "PATH=/usr/bin", "ASHTERM_SID=abc=def", ""] {
            bytes += Array(string.utf8) + [0]
        }
        bytes += Array("executable_path=/usr/bin/node".utf8) + [0]

        let parsed = bytes.withUnsafeBytes { ProcessArguments.parse($0) }
        #expect(parsed?.arguments == ["node", "server.js"])
        #expect(parsed?.environment == ["PATH": "/usr/bin", "ASHTERM_SID": "abc=def"])
    }

    @Test func rejectsTruncatedBuffer() {
        #expect([UInt8]([1, 0]).withUnsafeBytes { ProcessArguments.parse($0) } == nil)
    }
}

@Suite struct GitParsingTests {
    @Test func parsesBranchCountsAndUpstream() {
        let output = """
        # branch.oid 1234567890abcdef
        # branch.head feature/cart
        # branch.upstream origin/feature/cart
        # branch.ab +2 -1
        1 M. N... 100644 100644 100644 aaa bbb staged.swift
        1 .M N... 100644 100644 100644 aaa bbb modified.swift
        1 MM N... 100644 100644 100644 aaa bbb both.swift
        2 R. N... 100644 100644 100644 aaa bbb R100 new.swift\told.swift
        u UU N... 100644 100644 100644 100644 aaa bbb ccc conflict.swift
        ? untracked.txt
        """
        let status = GitInspector.parsePorcelainV2(output, repositoryRoot: "/repo")
        #expect(status.branch == "feature/cart")
        #expect(status.upstream == "origin/feature/cart")
        #expect(status.ahead == 2 && status.behind == 1)
        #expect(status.staged == 3)
        #expect(status.modified == 2)
        #expect(status.conflicted == 1)
        #expect(status.untracked == 1)
        #expect(status.isDirty)
        #expect(status.changes.map(\.path) == ["staged.swift", "modified.swift", "both.swift", "new.swift",
                                               "conflict.swift", "untracked.txt"])
        #expect(status.changes.map(\.kind) == [.modified, .modified, .modified, .renamed, .conflicted, .untracked])
        #expect(status.changes.map(\.staged) == [true, false, true, true, false, false])
    }

    @Test func createsWorktreeInsideRepository() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-wt-\(UUID())")
        let repo = base.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        func git(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", repo.path, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
        }
        try git("init", "-q")
        try "x".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git("add", ".")
        try git("commit", "-qm", "init")

        let path = try GitInspector.addWorktree(repository: repo.path, branch: "agent/fix tests")
        #expect(URL(fileURLWithPath: path).standardizedFileURL.path
                == repo.appendingPathComponent(".worktrees/agent-fix-tests").standardizedFileURL.path)
        #expect(GitInspector.status(at: repo.path)?.changes.isEmpty == true)
        let status = try #require(GitInspector.status(at: path))
        #expect(status.isLinkedWorktree)
        #expect(throws: GitInspector.WorktreeError.self) {
            try GitInspector.addWorktree(repository: base.path, branch: "x")
        }
    }

    @Test func keepsSpacesInChangedPaths() {
        let output = "1 .M N... 100644 100644 100644 aaa bbb My File.txt\n? new folder/a b.txt\n"
        let status = GitInspector.parsePorcelainV2(output, repositoryRoot: "/r")
        #expect(status.changes.map(\.path) == ["My File.txt", "new folder/a b.txt"])
    }

    @Test func detachedHeadHasNoBranch() {
        let status = GitInspector.parsePorcelainV2("# branch.oid abc\n# branch.head (detached)\n", repositoryRoot: "/r")
        #expect(status.branch == nil)
        #expect(status.headCommit == "abc")
        #expect(!status.isDirty)
    }
}

// MARK: - Tree and sessions

@Suite struct ProcessTreeTests {
    let tree = ProcessTree([
        process(1, parent: 0, name: "launchd"),
        process(10, parent: 1),
        process(11, parent: 10),
        process(12, parent: 11),
        process(13, parent: 10),
    ])

    @Test func descendantsAreBreadthFirst() {
        #expect(tree.descendants(of: 10).map(\.pid) == [11, 13, 12])
    }

    @Test func ancestorsGoUpToRoot() {
        #expect(tree.ancestors(of: 12).map(\.pid) == [11, 10, 1])
    }

    @Test func survivesParentCycles() {
        let cyclic = ProcessTree([process(5, parent: 6), process(6, parent: 5)])
        #expect(cyclic.ancestors(of: 5).map(\.pid) == [6])
        #expect(cyclic.descendants(of: 5).map(\.pid) == [6])
    }
}

@Suite struct SessionResolverTests {
    @Test func groupsByTTYAndInheritsForDetachedChildren() {
        let tree = ProcessTree([
            process(1, parent: 0, name: "launchd"),
            process(100, parent: 1, name: "login", tty: "ttys001"),
            process(101, parent: 100, name: "zsh", tty: "ttys001"),
            // Dropped its tty via setsid, but its parent is still in the session.
            process(102, parent: 101, name: "node"),
            process(200, parent: 1, name: "login", tty: "ttys002"),
            // Reparented to launchd without a tag: lost.
            process(300, parent: 1, name: "orphan"),
        ])
        let groups = SessionResolver.groups(in: tree)
        #expect(groups.map(\.key) == [.tty("ttys001"), .tty("ttys002")])
        #expect(groups[0].processes.map(\.pid) == [100, 101, 102])
        #expect(groups[0].roots.map(\.pid) == [100])
    }

    @Test func ashtermTagWinsAndFindsOrphans() {
        let env = [SessionResolver.environmentKey: "S1"]
        let tree = ProcessTree([
            process(1, parent: 0, name: "launchd"),
            process(100, parent: 1, name: "zsh", tty: "ttys003", environment: env),
            process(101, parent: 100, name: "claude", tty: "ttys003", environment: env),
            // Daemonized and reparented to launchd, still carries the tag.
            process(400, parent: 1, name: "node", environment: env),
        ])
        let groups = SessionResolver.groups(in: tree)
        #expect(groups.count == 1)
        #expect(groups[0].key == .ashterm("S1"))
        #expect(Set(groups[0].processes.map(\.pid)) == [100, 101, 400])
        #expect(Set(groups[0].roots.map(\.pid)) == [100, 400])
    }

    @Test func knownLeaderKeepsProcessesAfterTabClosed() {
        // The tab's shell (pid 500) is gone; its nohup'ed child lost the tty and was reparented.
        let tree = ProcessTree([
            process(1, parent: 0, name: "launchd"),
            process(501, parent: 1, name: "caffeinate", leader: 500),
            process(502, parent: 1, name: "unrelated", leader: 502),
        ])
        let groups = SessionResolver.groups(in: tree, knownLeaders: [500: .ashterm("S2")])
        #expect(groups.map(\.key) == [.ashterm("S2")])
        #expect(groups[0].processes.map(\.pid) == [501])
    }
}

@Suite struct ClassifierTests {
    @Test func recognizesClaudeByArgv0AndByPackage() {
        let native = process(1, parent: 0, name: "2.1.296", arguments: ["claude", "--resume"])
        #expect(ProcessClassifier.classify(native) == ProcessClassification(kind: .agent, label: "Claude Code"))

        let npm = process(2, parent: 0, name: "node",
                          arguments: ["node", "/opt/lib/node_modules/@anthropic-ai/claude-code/cli.js"])
        #expect(ProcessClassifier.classify(npm).label == "Claude Code")
    }

    @Test func recognizesAntigravityCLI() {
        let agy = process(1, parent: 0, name: "agy", arguments: ["/Users/me/.local/bin/agy", "-i", "hi"])
        #expect(ProcessClassifier.classify(agy) == ProcessClassification(kind: .agent, label: "Antigravity CLI"))
    }

    @Test func recognizesShellsMCPAndDevServers() {
        #expect(ProcessClassifier.classify(process(1, parent: 0, arguments: ["-zsh"])).kind == .shell)
        #expect(ProcessClassifier.classify(
            process(2, parent: 0, arguments: ["node", "/x/@modelcontextprotocol/server-git/index.js"])).kind == .mcpServer)
        #expect(ProcessClassifier.classify(process(3, parent: 0, arguments: ["node", "server.js"], ports: [3000])).kind == .devServer)
        #expect(ProcessClassifier.classify(process(4, parent: 0, arguments: ["node", "script.js"])).kind == .other)
    }
}

// MARK: - Live system

@Suite(.serialized) struct LiveCollectorTests {
    @Test func seesCurrentProcessWithDetails() throws {
        var collector = ProcessCollector()
        _ = collector.snapshot()
        let snapshot = collector.snapshot()
        let me = try #require(snapshot.processes[getpid()])
        #expect(me.ppid == getppid())
        #expect(me.usage != nil)
        #expect(me.cpuPercent != nil)
        #expect(me.executablePath != nil)
        #expect(me.workingDirectory == FileManager.default.currentDirectoryPath)
        #expect(me.environment?["PATH"] != nil)
    }

    @Test func childInheritsSessionLeader() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["10"]
        try child.run()
        defer { child.terminate() }

        var collector = ProcessCollector(options: [])
        let snapshot = collector.snapshot()
        let record = try #require(snapshot.processes[child.processIdentifier])
        #expect(record.ppid == getpid())
        #expect(record.sessionLeader == getsid(0))
        // Apple platform binaries hide their environment; this is why sessionLeader exists.
        #expect(snapshot.processes[getpid()]?.sessionLeader == getsid(0))
    }

    @Test func reportsListeningPort() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        try #require(fd >= 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(bound == 0 && listen(fd, 1) == 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        let port = UInt16(bigEndian: address.sin_port)

        var collector = ProcessCollector(options: .ports)
        let me = try #require(collector.snapshot().processes[getpid()])
        #expect(me.listeningPorts.contains(ListeningPort(port: port, family: .ipv4)))
    }
}

@Suite(.serialized) struct ProcessSignalerTests {
    private func spawnSleep(_ arguments: [String] = ["30"]) throws -> (Process, ProcessIdentity) {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = arguments
        try child.run()
        var collector = ProcessCollector(options: [])
        let record = try #require(collector.snapshot().processes[child.processIdentifier])
        return (child, record.identity)
    }

    @Test func terminatesAndReportsNoSurvivors() async throws {
        let (child, identity) = try spawnSleep()
        #expect(ProcessSignaler.isAlive(identity))
        let survivors = await ProcessSignaler.terminate([identity], gracePeriod: .seconds(2))
        child.waitUntilExit()
        #expect(survivors.isEmpty)
        #expect(!ProcessSignaler.isAlive(identity))
    }

    @Test func refusesToSignalReusedPID() throws {
        let (child, identity) = try spawnSleep()
        defer { child.terminate() }
        let impostor = ProcessIdentity(pid: identity.pid, startTime: identity.startTime.addingTimeInterval(-60))
        #expect(!ProcessSignaler.isAlive(impostor))
        #expect(!ProcessSignaler.send(SIGTERM, to: impostor))
        #expect(child.isRunning)
    }
}

// MARK: - Claude Code

@Suite struct ClaudeCodeTests {
    @Test func parsesSessionFileAndRejectsOtherPID() throws {
        let json = Data("""
        {"pid":42,"sessionId":"abc-123","cwd":"/tmp/p","startedAt":1791800260015,"version":"2.1.293",
         "name":"demo","status":"idle","statusUpdatedAt":1791804939708,"futureField":true}
        """.utf8)
        let info = try #require(ClaudeCode.parseSessionInfo(json, pid: 42))
        #expect(info.sessionID == "abc-123")
        #expect(info.status == "idle")
        #expect(info.workingDirectory == "/tmp/p")
        #expect(info.startedAt == Date(timeIntervalSince1970: 1_791_800_260.015))
        #expect(ClaudeCode.parseSessionInfo(json, pid: 43) == nil)
    }

    @Test func encodesProjectFolderLikeClaudeCode() {
        #expect(ClaudeCode.projectFolderName(for: "/Users/me/Sites/MBX Solutions/ashTerm") == "-Users-me-Sites-MBX-Solutions-ashTerm")
        #expect(ClaudeCode.projectFolderName(for: "/Users/me/site.com/face_eng") == "-Users-me-site-com-face-eng")
    }

    private func line(id: String, model: String = "claude-opus-5-5", input: Int, output: Int,
                      read: Int = 0, write1h: Int = 0, stop: String = "end_turn", sidechain: Bool = false) -> String {
        """
        {"type":"assistant","isSidechain":\(sidechain),"timestamp":"2026-10-12T10:00:00.000Z","message":{"id":"\(id)","model":"\(model)","stop_reason":"\(stop)","content":[{"type":"text","text":"usage"}],"usage":{"input_tokens":\(input),"output_tokens":\(output),"cache_read_input_tokens":\(read),"cache_creation_input_tokens":\(write1h),"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":\(write1h)}}}}

        """
    }

    @Test func readsIncrementallyAndDeduplicatesMessages() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = line(id: "m1", input: 10, output: 100, read: 1000, write1h: 500, stop: "tool_use")
        // Same message written twice (one line per content block), plus a half-written line.
        let partial = String(line(id: "m2", input: 5, output: 50).prefix(40))
        try Data((first + first + #"{"type":"user","message":{"content":"x"}}"# + "\n" + partial).utf8).write(to: url)

        var reader = ClaudeTranscriptReader(url: url)
        var changed = reader.update()
        #expect(changed)
        #expect(reader.summary.requestCount == 1)
        #expect(reader.summary.usage == TokenUsage(input: 10, output: 100, cacheRead: 1000, cacheWrite1h: 500))
        #expect(reader.summary.lastStopReason == "tool_use")
        #expect(reader.summary.contextTokens == 1510)

        let rest = String(line(id: "m2", input: 5, output: 50).dropFirst(40))
            + line(id: "s1", model: "claude-haiku-5-5", input: 7, output: 7, sidechain: true)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(rest.utf8))
        try handle.close()

        changed = reader.update()
        #expect(changed)
        #expect(reader.summary.requestCount == 3)
        #expect(reader.summary.usageByModel["claude-opus-5-5"]?.output == 150)
        #expect(reader.summary.usageByModel["claude-haiku-5-5"]?.input == 7)
        // A subagent request does not change the main thread's context or stop reason.
        #expect(reader.summary.contextTokens == 5)
        #expect(reader.summary.lastStopReason == "end_turn")
        changed = reader.update()
        #expect(!changed)
    }

    @Test func collectsToolCallsWithResults() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-tools-\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let lines = [
            #"{"type":"assistant","timestamp":"2026-10-12T12:41:15.113Z","message":{"id":"m1","model":"claude-sonnet-5-5","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"python3 -c \"print(10*10)\"","description":"Run Python"}}],"usage":{"input_tokens":1,"output_tokens":2}}}"#,
            #"{"type":"user","timestamp":"2026-10-12T12:41:15.174Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":false,"content":"100"}]}}"#,
            #"{"type":"assistant","timestamp":"2026-10-12T12:41:16.000Z","message":{"id":"m2","model":"claude-sonnet-5-5","content":[{"type":"tool_use","id":"t2","name":"Read","input":{"file_path":"/p/README.md"}}],"usage":{"input_tokens":1,"output_tokens":2}}}"#,
            #"{"type":"user","timestamp":"2026-10-12T12:41:16.500Z","message":{"content":[{"type":"tool_result","tool_use_id":"t2","is_error":true,"content":[{"type":"text","text":"File not found"}]}]}}"#,
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        var reader = ClaudeTranscriptReader(url: url)
        reader.update()
        let actions = reader.summary.actions
        #expect(actions.map(\.tool) == ["Bash", "Read"])
        #expect(actions[0].summary == #"python3 -c "print(10*10)""#)
        #expect(actions[0].detail == "Run Python")
        #expect(actions[0].outputPreview == "100")
        #expect(actions[0].failed == false)
        #expect(abs((actions[0].duration ?? 0) - 0.061) < 0.001)
        #expect(actions[1].summary == "/p/README.md")
        #expect(actions[1].failed == true)
        #expect(actions[1].outputPreview == "File not found")
        #expect(reader.summary.toolCounts == ["Bash": 1, "Read": 1])
        #expect(reader.summary.requestCount == 2)
    }

    @Test func firstUsageTimeComesFromTheFirstUsageLineOnly() {
        func line(_ id: String, _ timestamp: String?) -> String {
            let time = timestamp.map { #""timestamp":"\#($0)","# } ?? ""
            return #"{"type":"assistant",\#(time)"message":{"id":"\#(id)","model":"m","usage":{"input_tokens":1}}}"# + "\n"
        }
        var reader = ClaudeTranscriptReader(url: URL(fileURLWithPath: "/nonexistent"))
        reader.ingest(Data((line("a", "2026-01-01T00:00:00.000Z") + line("b", "2026-02-01T00:00:00.000Z")).utf8))
        #expect(reader.summary.firstUsageAt == Date(timeIntervalSince1970: 1_767_225_600))

        var untimed = ClaudeTranscriptReader(url: URL(fileURLWithPath: "/nonexistent"))
        untimed.ingest(Data((line("a", nil) + line("b", "2026-02-01T00:00:00.000Z")).utf8))
        #expect(untimed.summary.firstUsageAt == nil)
    }

    @Test func pricesKnownModelsAndRefusesUnknown() throws {
        let opus = try #require(ModelPricing.price(for: "claude-opus-5-5[1m]"))
        // 1M input at $4, 1M output at $20, 1M cache read at $0.20, 1M 1h-write at 2 × $4.
        let usage = TokenUsage(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000, cacheWrite1h: 1_000_000)
        #expect(abs(opus.cost(of: usage) - 32.2) < 0.0001)
        #expect(ModelPricing.price(for: "claude-opus-5")?.input == 5)
        let haiku = try #require(ModelPricing.price(for: "claude-haiku-5-5"))
        #expect(abs(haiku.cost(of: TokenUsage(input: 200_000)) - 0.1) < 0.0001)
        #expect(ModelPricing.price(for: "gpt-5") == nil)
    }
}

// MARK: - History

@Suite struct HistoryStoreTests {
    private func makeStore() throws -> HistoryStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-history-\(UUID()).sqlite")
        return try HistoryStore(url: url)
    }

    private let t0 = Date(timeIntervalSince1970: 1_791_800_000)

    @Test func onlyTheAPIHasACost() async throws {
        let store = try makeStore()
        try await store.startSession(HistorySession(id: "s1", name: "shop", directory: "/w/shop", startedAt: t0))
        for (id, billing, cost) in [("a", ClaudeBilling.api, 1.5), ("s", .subscription, 7), ("l", .local, 9)] {
            try await store.saveAgent(HistoryAgent(
                sessionID: "s1", agentSessionID: id, label: "Claude Code", name: nil, model: nil,
                firstSeen: t0, lastSeen: t0 + 1, usage: TokenUsage(input: 1), costUSD: cost, requests: 1,
                billing: billing))
        }
        try await store.endSession(id: "s1", at: t0 + 2, outputPath: nil)
        #expect(try await store.sessions().first?.costUSD == 1.5)
        let records = try await store.usage(from: .distantPast, to: .distantFuture)
        #expect(records.compactMap(\.agent.costUSD) == [1.5])
        #expect(records.count == 3)
    }

    @Test func recordsAndReadsASession() async throws {
        let store = try makeStore()
        try await store.startSession(HistorySession(id: "s1", name: "shop", directory: "/w/shop", startedAt: t0))
        try await store.updateSession(id: "s1", name: "shop", directory: "/w/shop", gitBranch: "main",
                                      cpu: 40, memory: 500, processes: 3)
        // Peaks never go down.
        try await store.updateSession(id: "s1", name: "shop", directory: "/w/shop", gitBranch: nil,
                                      cpu: 5, memory: 100, processes: 1)
        try await store.startCommand(sessionID: "s1", command: "npm run dev", directory: "/w/shop", at: t0 + 5)
        try await store.finishCommand(sessionID: "s1", exitCode: 130, at: t0 + 65)
        try await store.saveAgent(HistoryAgent(
            sessionID: "s1", agentSessionID: "c1", label: "Claude Code", name: "cart", model: "claude-opus-5-5",
            firstSeen: t0 + 70, lastSeen: t0 + 90, usage: TokenUsage(input: 10, output: 20, cacheRead: 30),
            costUSD: 1.5, requests: 2))
        // Updating the same agent replaces its totals.
        try await store.saveAgent(HistoryAgent(
            sessionID: "s1", agentSessionID: "c1", label: "Claude Code", name: "cart", model: nil,
            firstSeen: t0 + 70, lastSeen: t0 + 120, usage: TokenUsage(input: 10, output: 40, cacheRead: 50),
            costUSD: 2.5, requests: 3))
        try await store.endSession(id: "s1", at: t0 + 200, outputPath: "/tmp/s1.txt")

        let session = try #require(try await store.sessions().first)
        #expect(session.gitBranch == "main")
        #expect(session.cpuPeak == 40 && session.memoryPeak == 500 && session.processPeak == 3)
        #expect(session.endedAt == t0 + 200)
        #expect(session.tokens == 100)
        #expect(session.costUSD == 2.5)
        #expect(session.commandCount == 1)
        #expect(session.agentLabels == ["Claude Code"])

        let command = try #require(try await store.commands(sessionID: "s1").first)
        #expect(command.exitCode == 130 && command.endedAt == t0 + 65)
        let agent = try #require(try await store.agents(sessionID: "s1").first)
        #expect(agent.model == "claude-opus-5-5")
        #expect(agent.requests == 3)
    }

    @Test func searchesCommandsAndClosesDanglingSessions() async throws {
        let store = try makeStore()
        try await store.startSession(HistorySession(id: "a", name: "api", directory: "/w/api", startedAt: t0))
        try await store.startSession(HistorySession(id: "b", name: "web", directory: "/w/web", startedAt: t0 + 10))
        try await store.startCommand(sessionID: "a", command: "cargo test", directory: nil, at: t0 + 30)
        #expect(try await store.sessions(search: "cargo").map(\.id) == ["a"])
        #expect(try await store.sessions(search: "w/").map(\.id) == ["b", "a"])
        #expect(try await store.sessions(search: "100%").isEmpty)

        // "b" is still open in the app; "a" was left open by a crash.
        try await store.closeDanglingSessions(except: ["b"])
        let sessions = try await store.sessions()
        #expect(sessions.first { $0.id == "a" }?.endedAt == t0 + 30)
        #expect(sessions.first { $0.id == "b" }?.endedAt == nil)
    }

    @Test func mergesProcessPeaksAndDeletesOldSessions() async throws {
        let store = try makeStore()
        try await store.startSession(HistorySession(id: "s", name: "x", directory: "/x", startedAt: t0))
        let identity = ProcessIdentity(pid: 42, startTime: t0)
        func process(cpu: Double, memory: UInt64, ports: [UInt16], seen: Date) -> HistoryProcess {
            HistoryProcess(sessionID: "s", identity: identity, name: "node", command: "node server.js", kind: "devServer",
                           firstSeen: t0, lastSeen: seen, cpuPeak: cpu, memoryPeak: memory, ports: ports)
        }
        try await store.saveProcesses([process(cpu: 80, memory: 100, ports: [3000], seen: t0 + 1)])
        try await store.saveProcesses([process(cpu: 10, memory: 300, ports: [], seen: t0 + 9)])
        let saved = try #require(try await store.processes(sessionID: "s").first)
        #expect(saved.cpuPeak == 80 && saved.memoryPeak == 300)
        #expect(saved.ports == [3000])
        #expect(saved.lastSeen == t0 + 9)

        try await store.startSession(HistorySession(id: "open", name: "y", directory: "/y", startedAt: t0))
        try await store.startSession(HistorySession(id: "closed", name: "z", directory: "/z", startedAt: t0))
        try await store.endSession(id: "closed", at: t0 + 1, outputPath: "/tmp/z.txt")
        #expect(try await store.deleteAllEndedSessions() == ["/tmp/z.txt"])
        #expect(Set(try await store.sessions().map(\.id)) == ["s", "open"])
        try await store.deleteSession(id: "open")

        try await store.endSession(id: "s", at: t0 + 10, outputPath: "/tmp/out.txt")
        let removed = try await store.deleteSessions(endedBefore: t0 + 11)
        #expect(removed == ["/tmp/out.txt"])
        #expect(try await store.sessions().isEmpty)
        #expect(try await store.processes(sessionID: "s").isEmpty)
    }
}

@Suite struct ControlSocketTests {
    @Test func roundTripsARequest() async throws {
        let path = "/tmp/ashterm-test-\(UUID().uuidString.prefix(8)).sock"
        let server = ControlServer(path: path) { request in
            ControlResponse(ok: request.command == .notify, message: request.text.uppercased())
        }
        try server.start()
        defer { server.stop() }

        let response = try await Task.detached {
            try ControlSocket.send(ControlRequest(sessionID: "s1", command: .notify, text: "готово", directory: "/tmp"), to: path)
        }.value
        #expect(response == ControlResponse(ok: true, message: "ГОТОВО"))
        // The socket is private to the user.
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
    }

    @Test func reportsWhenAppIsNotRunning() {
        #expect(throws: ControlError.self) {
            try ControlSocket.send(ControlRequest(sessionID: "s", command: .name, text: "", directory: nil),
                                   to: "/tmp/ashterm-missing-\(UUID()).sock")
        }
    }
}

@Suite(.serialized) struct SpawnWatcherTests {
    @Test func catchesShortLivedChildrenAndTheirExit() async throws {
        let events = Mutex<[SpawnedProcess]>([])
        let watcher = SpawnWatcher { event in events.withLock { $0.append(event) } }
        defer { watcher.stop() }
        watcher.watch(getpid())

        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "/bin/echo hi >/dev/null; /bin/sleep 0.1"]
        try child.run()
        child.waitUntilExit()
        try await Task.sleep(for: .milliseconds(400))

        let seen = events.withLock { $0 }
        #expect(seen.contains { $0.command.contains("/bin/sh -c") && $0.root == getpid() })
        // Exact command: other tests run in parallel in this process and spawn their own sleeps.
        let sleep = try #require(seen.last { $0.command == "/bin/sleep 0.1" })
        #expect(sleep.exitedAt != nil)
        #expect((sleep.duration ?? 0) >= 0.09)
    }
}

@Suite struct ProjectScannerTests {
    @Test func findsAgentProjectsGroupsAndSkipsWrappers() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ashterm-projects-\(UUID())")
        let claude = fm.temporaryDirectory.appendingPathComponent("ashterm-claude-\(UUID())")
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: claude)
        }
        func folder(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func file(_ path: String) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        try file("alpha/CLAUDE.md")
        try folder("alpha/.git")
        try file("library/package.json")                    // git or a manifest alone: not a project
        try folder("library/.git")
        try file("Clients/acme/AGENTS.md")
        try file("Clients/acme/inner/CLAUDE.md")            // inside a project: not scanned
        try file("Clients/notes.txt")
        try folder("Clients/Old Stuff/notes")                // nothing inside: not a group
        try folder("Clients/Deep/site/.claude")             // root/group/group/project: found
        try file("Clients/Deep/readme.txt")
        try file("Clients/Deep/Deeper/x/CLAUDE.md")         // one level deeper: not scanned
        try file("Clients/Deep/Deeper/other.txt")
        try file("Wrapper/.DS_Store")
        try file("Wrapper/app/Tool/CLAUDE.md")             // wrappers with one folder: looked through
        let used = try folder("used-by-claude")
        try folder("empty")
        try folder("alpha/node_modules/pkg/.git")

        // Claude Code ran in "used-by-claude": its transcripts live under the encoded real path.
        let transcripts = claude.appendingPathComponent(ClaudeCode.projectFolderName(for: used.resolvingSymlinksInPath().path))
        try fm.createDirectory(at: transcripts, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: transcripts.appendingPathComponent("s.jsonl"))

        let nodes = ProjectScanner.scan(root: root, claudeProjects: claude)
        try #require(nodes.map(\.name) == ["Clients", "alpha", "Tool", "used-by-claude"])

        let clients = nodes[0]
        #expect(clients.kind == .group)
        try #require(clients.children.map(\.name) == ["Deep", "acme"])
        #expect(clients.projectCount == 2)
        #expect(clients.children[0].children.map(\.name) == ["site"])
        #expect(clients.children[0].children.first?.markers == .claudeSettings)
        #expect(clients.children[1].markers == .otherAgents)

        #expect(nodes[1].markers == [.claudeMD, .git])
        #expect(nodes[1].markers.isClaudeProject)
        #expect(nodes[2].path.hasSuffix("Wrapper/app/Tool"))
        #expect(nodes[3].markers == .claudeHistory)
        #expect(nodes[3].lastClaudeUse != nil)
    }
}

@Suite struct ClaudeBillingTests {
    private func home(login: Bool) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        if login { try Data(#"{"oauthAccount":{"billingType":"stripe_subscription"}}"#.utf8).write(to: dir.appendingPathComponent(".claude.json")) }
        return dir
    }

    @Test func loginWithoutKeyIsSubscription() throws {
        let home = try home(login: true)
        #expect(ClaudeBilling.detect(environment: [:], configDirectory: home.appendingPathComponent(".claude"), home: home) == .subscription)
    }

    @Test func apiKeyBeatsLogin() throws {
        let home = try home(login: true)
        let billing = ClaudeBilling.detect(environment: ["ANTHROPIC_API_KEY": "sk-test"],
                                           configDirectory: home.appendingPathComponent(".claude"), home: home)
        #expect(billing == .api)
    }

    @Test func localServerIsLocal() throws {
        let home = try home(login: true)
        let billing = ClaudeBilling.detect(environment: ["ANTHROPIC_BASE_URL": "http://localhost:11434", "ANTHROPIC_AUTH_TOKEN": "local"],
                                           configDirectory: home.appendingPathComponent(".claude"), home: home)
        #expect(billing == .local)
        #expect(!ClaudeBilling.isLocal("https://api.anthropic.com"))
    }

    @Test func noLoginIsAPI() throws {
        let home = try home(login: false)
        #expect(ClaudeBilling.detect(environment: [:], configDirectory: home.appendingPathComponent(".claude"), home: home) == .api)
    }
}
