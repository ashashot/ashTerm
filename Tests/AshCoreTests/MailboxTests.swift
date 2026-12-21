import Foundation
import Testing
@testable import AshCore

/// An empty project folder, removed after the test.
private func mailboxProject() throws -> String {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("ashterm-mailbox-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
}

private func addAgent(_ project: String, _ name: String = "qa") throws -> RoomAgent {
    try RoomStore.addAgent(project: project, name: name, roleID: "qa", presetID: "claude",
                           model: nil, worktree: false, directory: project)
}

private func current(_ project: String, _ id: String) throws -> RoomAgent {
    try #require(RoomStore.load(project: project)?.agents.first { $0.id == id })
}

@Suite struct MailboxTests {
    @Test func letterFormatStaysTheSame() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        try RoomStore.postMessage(project: project, from: "Lead Dev", to: "qa", text: "  hello\n")
        try RoomStore.postMessage(project: project, rawSender: "other:bob", to: "qa", text: "second")
        let text = try #require(RoomStore.readInbox(project: project, agent: "qa"))
        let lines = text.components(separatedBy: "\n")
        #expect(lines[0] == "")
        #expect(lines[1] == "---")
        #expect(lines[2].hasSuffix(" from lead-dev:"))
        #expect(lines[3] == "hello")
        #expect(lines[5] == "---")
        #expect(lines[6].hasSuffix(" from other:bob:"))
        #expect(lines[7] == "second")
        #expect(text.hasSuffix("second\n"))
    }

    @Test func concurrentLettersAreAllKept() async throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<64 {
                group.addTask {
                    try? RoomStore.postMessage(project: project, from: "a", to: "qa", text: "letter-\(index)-end")
                }
            }
        }
        let text = try #require(RoomStore.readInbox(project: project, agent: "qa"))
        for index in 0..<64 { #expect(text.contains("letter-\(index)-end")) }
        #expect(text.components(separatedBy: "\n---\n").count == 65)
    }

    @Test func unreadUsesTheRosterMarkNotAStaleCopy() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "первое")
        #expect(try RoomStore.unread(project: project, agent: agent).contains("первое"))
        // The same stale copy again: the letter was already read.
        #expect(try RoomStore.unread(project: project, agent: agent).isEmpty)
    }

    @Test func multibyteAndEmojiKeepTheMark() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "привет 👨‍👩‍👧 é")
        _ = try RoomStore.unread(project: project, agent: current(project, agent.id))
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "ещё 🇦🇲")
        let fresh = try RoomStore.unread(project: project, agent: current(project, agent.id))
        #expect(fresh.hasSuffix("ещё 🇦🇲"))
        #expect(!fresh.contains("привет"))
    }

    @Test func rewrittenMailboxIsShownFromTheStart() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: String(repeating: "x", count: 200))
        _ = try RoomStore.unread(project: project, agent: current(project, agent.id))
        try "\n---\nnew start\n".write(to: RoomStore.inboxURL(for: project, agent: agent.name),
                                       atomically: true, encoding: .utf8)
        #expect(try RoomStore.unread(project: project, agent: current(project, agent.id)) == "---\nnew start")
    }

    @Test func damagedBytesDoNotResetTheMark() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "first")
        let url = RoomStore.inboxURL(for: project, agent: agent.name)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([0xFF, 0x0A]))
        try handle.close()
        _ = try RoomStore.unread(project: project, agent: current(project, agent.id))
        #expect(try current(project, agent.id).inboxRead ?? 0 > 0)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "second")
        let fresh = try RoomStore.unread(project: project, agent: current(project, agent.id))
        #expect(fresh.contains("second"))
        #expect(!fresh.contains("first"))
    }

    @Test func missingMailboxIsEmpty() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        #expect(RoomStore.readInbox(project: project, agent: agent.name) == nil)
        #expect(try RoomStore.unread(project: project, agent: agent).isEmpty)
        #expect(try current(project, agent.id).inboxRead == 0)
    }

    @Test func unreadHandsOverTheWholeMailboxWithoutLosingTheStart() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        // Longer than any display limit once had: the start must survive, not be cut off while
        // the whole mailbox is still marked read.
        let head = "HEAD-MARKER"
        let body = String(repeating: "y", count: 30_000)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: head + body + "TAIL")
        let fresh = try RoomStore.unread(project: project, agent: current(project, agent.id))
        #expect(fresh.contains(head), "the beginning of a long letter is not dropped")
        #expect(fresh.hasSuffix("TAIL"), "and its end arrives too")
        #expect(try current(project, agent.id).inboxRead ?? 0 > 0, "the mark moved to what was handed over")
        #expect(try RoomStore.unread(project: project, agent: current(project, agent.id)).isEmpty,
                "a second read finds nothing new")
    }

    @Test func agentOutsideTheRosterStillGetsItsMail() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        try RoomStore.removeAgent(project: project, id: agent.id)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "orphan")
        #expect(try RoomStore.unread(project: project, agent: agent).contains("orphan"))
    }

    @Test func negativeMarkShowsTheWholeMailbox() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "everything")
        try RoomStore.update(project: project) { $0.agents[0].inboxRead = -5 }
        #expect(try RoomStore.unread(project: project, agent: current(project, agent.id)).contains("everything"))
        #expect(try current(project, agent.id).inboxRead ?? 0 > 0)
    }

    @Test func symlinkedMailboxIsNotFollowed() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let target = URL(fileURLWithPath: project).appendingPathComponent("outside.txt")
        try "keep".write(to: target, atomically: true, encoding: .utf8)
        let url = RoomStore.inboxURL(for: project, agent: "qa")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        #expect(throws: (any Error).self) {
            try RoomStore.postMessage(project: project, from: "a", to: "qa", text: "leak")
        }
        #expect(try String(contentsOf: target, encoding: .utf8) == "keep")
        #expect(RoomStore.readInbox(project: project, agent: "qa") == nil)
    }

    @Test func unreadableMailboxKeepsTheMark() throws {
        let project = try mailboxProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try addAgent(project)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "first")
        _ = try RoomStore.unread(project: project, agent: current(project, agent.id))
        let mark = try current(project, agent.id).inboxRead
        let url = RoomStore.inboxURL(for: project, agent: agent.name)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        #expect(throws: (any Error).self) { try RoomStore.unread(project: project, agent: current(project, agent.id)) }
        #expect(try current(project, agent.id).inboxRead == mark)
    }
}
