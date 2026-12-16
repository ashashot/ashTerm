import Foundation
import Testing
@testable import AshCore

private func tempProject() throws -> String {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("ashterm-routing-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
}

private func member(_ name: String, room: String, paused: Bool? = nil) -> RoomAgent {
    var agent = RoomAgent(id: name, name: name, roleID: "qa", presetID: "claude", directory: "/p", roomID: room)
    agent.isPaused = paused
    return agent
}

/// Regression tests for the rules that decide who may write to whom and what a letter leaves behind.
@Suite struct MessageRoutingTests {
    @Test func aLoneAgentLeadsAndTalksAcrossRooms() {
        let roster = Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")],
                            agents: [member("a1", room: "a"), member("b1", room: "b")])
        #expect(roster.canSend(from: roster.agents[0], to: roster.agents[1]))
        #expect(roster.canSend(from: roster.agents[1], to: roster.agents[0]))
    }

    @Test func aPausedAgentStopsLeadingSoTheOnlyActiveOneDoes() {
        var roster = Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")],
                            agents: [member("a1", room: "a", paused: true), member("a2", room: "a"),
                                     member("b1", room: "b")])
        roster.appoint(roster.agents[0])
        #expect(!roster.isLead(roster.agents[0]))
        #expect(roster.isLead(roster.agents[1]))
        #expect(roster.canSend(from: roster.agents[2], to: roster.agents[1]))
        #expect(!roster.canSend(from: roster.agents[2], to: roster.agents[0]))
        // Inside the room a paused agent still gets mail.
        #expect(roster.canSend(from: roster.agents[1], to: roster.agents[0]))
    }

    @Test func aRoomWithoutALeadIsClosedToOtherRooms() {
        let roster = Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")],
                            agents: [member("a1", room: "a"), member("a2", room: "a"), member("b1", room: "b")])
        #expect(roster.lead(of: "a") == nil)
        #expect(!roster.canSend(from: roster.agents[2], to: roster.agents[0]))
        #expect(!roster.canSend(from: roster.agents[0], to: roster.agents[2]))
    }

    @Test func aLetterAcrossRoomsNamesBothRoomsOnce() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let first = try RoomStore.addAgent(project: project, name: "first", roleID: "qa", presetID: "claude",
                                           model: nil, worktree: false, directory: project)
        let second = try RoomStore.addAgent(project: project, name: "second", roleID: "qa", presetID: "claude",
                                            model: nil, worktree: false, directory: project)
        let other = try RoomStore.addRoom(project: project, name: "Other")
        try RoomStore.update(project: project) { roster in
            if let index = roster.agents.firstIndex(where: { $0.id == second.id }) { roster.agents[index].roomID = other.id }
        }
        let roster = try #require(RoomStore.load(project: project))
        let message = try RoomStore.send(project: project, from: roster.agents[0], to: [roster.agents[1]], text: "  hi  ")
        #expect(message.roomIDs == [Room.mainID, other.id].sorted())
        #expect(message.text == "hi")
        #expect(message.from == first.name)
    }

    @Test func oneLetterToSeveralAgentsFillsEveryMailbox() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agents = try ["a", "b"].map {
            try RoomStore.addAgent(project: project, name: $0, roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: project)
        }
        let message = try RoomStore.send(project: project, from: nil, to: agents, text: "all hands")
        #expect(message.to.map(\.name) == ["a", "b"])
        for agent in agents {
            #expect(RoomStore.readInbox(project: project, agent: agent.name)?.contains("from user:") == true)
        }
    }

    @Test func theSenderNameIsSanitizedInTheMailbox() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        try RoomStore.postMessage(project: project, from: "Back End!", to: "qa", text: "x")
        #expect(RoomStore.readInbox(project: project, agent: "qa")?.contains("from back-end:") == true)
    }

    @Test func mailAccumulatesAndOnlyTheNewPartIsUnread() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try RoomStore.addAgent(project: project, name: "qa", roleID: "qa", presetID: "claude",
                                           model: nil, worktree: false, directory: project)
        try RoomStore.postMessage(project: project, from: "lead", to: "qa", text: "one")
        let first = try RoomStore.unread(project: project, agent: agent)
        #expect(first.contains("one"))
        let reloaded = try #require(RoomStore.load(project: project)?.agents.first)
        try RoomStore.postMessage(project: project, from: "lead", to: "qa", text: "two")
        let second = try RoomStore.unread(project: project, agent: reloaded)
        #expect(second.contains("two") && !second.contains("one"))
        let reread = try #require(RoomStore.load(project: project)?.agents.first)
        #expect(try RoomStore.unread(project: project, agent: reread).isEmpty)
        #expect(try RoomStore.unread(project: project, agent: reread, all: true).contains("one"))
    }

    @Test func aRewrittenShorterMailboxIsShownFromTheStart() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        var agent = try RoomStore.addAgent(project: project, name: "qa", roleID: "qa", presetID: "claude",
                                           model: nil, worktree: false, directory: project)
        let url = try RoomStore.postMessage(project: project, from: "lead", to: "qa", text: "long long long long")
        agent.inboxRead = (try String(contentsOf: url, encoding: .utf8)).count + 100
        try "short".write(to: url, atomically: true, encoding: .utf8)
        #expect(try RoomStore.unread(project: project, agent: agent) == "short")
    }
}
