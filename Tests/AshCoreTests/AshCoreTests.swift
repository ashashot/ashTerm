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
