import Darwin
import Foundation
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
