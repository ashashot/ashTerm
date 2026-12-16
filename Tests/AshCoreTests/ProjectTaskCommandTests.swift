import Foundation
import Testing
@testable import AshCore

@Suite struct ProjectTaskCommandTests {
    private func tempProject() throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-task-command-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    private func agent(_ name: String, role: String = "qa", room: String) -> RoomAgent {
        RoomAgent(id: name, name: name, roleID: role, presetID: "claude", directory: "/p", roomID: room)
    }

    /// Rooms a and b; a1 leads a, a2 is plain, b1 is plain, pm manages.
    private var roster: Roster {
        var roster = Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")],
                            agents: [agent("a1", room: "a"), agent("a2", room: "a"), agent("b1", room: "b"),
                                     agent("pm", role: ProjectTaskStore.managerRoleID, room: "b")])
        roster.appoint(roster.agents[0])
        return roster
    }

    private func words(_ items: String...) -> String {
        String(data: try! JSONEncoder().encode(items), encoding: .utf8)!
    }

    private func store(_ project: String, _ tasks: [ProjectTask]) throws {
        for task in tasks {
            try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
        }
    }

    private func run(_ text: String, _ project: String, as name: String) throws -> (message: String, changed: Bool) {
        let roster = roster
        return try ProjectTaskCommand.run(text: text, project: project, roster: roster,
                                          caller: roster.agents.first { $0.id == name }!)
    }

    @Test func resultSurvivesCompletionAndCanBeCleared() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let task = ProjectTask(title: "Fix", description: "Requirements", roomID: "a", agentID: "a2")
        try store(project, [task])
        #expect(try !run(words(task.id), project, as: "a2").message.contains("Result:"))
        #expect(throws: ProjectTaskError.notFound(task.id)) {
            try run(words(task.id, "result", "Hidden"), project, as: "b1")
        }
        _ = try run(words(task.id, "result", "  Fixed", "parser.\nTests passed.  "), project, as: "a2")
        _ = try run(words(task.id, "status", "done"), project, as: "a2")
        let details = try run(words(task.id), project, as: "a1").message
        #expect(details.contains("Description:\nRequirements\nResult:\nFixed parser.\nTests passed."))
        #expect(throws: ProjectTaskCommandError.self) {
            try run(words(task.id, "result"), project, as: "a2")
        }
        let long = String(repeating: "a", count: ProjectTaskStore.maxResultLength + 1)
        #expect(throws: ProjectTaskError.resultTooLong) {
            try run(words(task.id, "result", long), project, as: "a2")
        }
        #expect(try run(words(task.id), project, as: "a1").message == details)
        _ = try run(words(task.id, "result", ""), project, as: "a2")
        #expect(try ProjectTaskStore.load(project: project).first?.result == nil)
    }

    @Test func listShowsOnlyAccessibleTasks() throws {
        let project = try tempProject()
        let mine = ProjectTask(title: "Mine", agentID: "a2")
        let other = ProjectTask(title: "Secret", roomID: "b")
        try store(project, [mine, other])

        let list = try run(words(), project, as: "a2").message
        #expect(list.contains(mine.id))
        #expect(!list.contains(other.id))
        #expect(!list.contains("Secret"))
        #expect(try run(words(), project, as: "pm").message.contains(other.id))
    }

    @Test func hiddenAndMissingTasksLookTheSame() throws {
        let project = try tempProject()
        let hidden = ProjectTask(title: "Secret", roomID: "b")
        try store(project, [hidden])

        for id in [hidden.id, "00000000"] {
            #expect(throws: ProjectTaskError.notFound(id)) { try run(words(id), project, as: "a2") }
            #expect(throws: ProjectTaskError.notFound(id)) { try run(words(id, "status", "done"), project, as: "a2") }
        }
    }

    @Test func detailsOfferCandidatesOnlyToManagersAndLeads() throws {
        let project = try tempProject()
        let task = ProjectTask(title: "Fix", roomID: "a", agentID: "a2")
        try store(project, [task])

        let lead = try run(words(task.id), project, as: "a1").message
        #expect(lead.contains("Can be assigned to: a1 (QA"))
        #expect(lead.contains("a2 (QA"))
        #expect(!lead.contains("b1"))
        #expect(lead.contains("Rooms: A (a)"))
        #expect(!lead.contains("B (b)"))
        let manager = try run(words(task.id), project, as: "pm").message
        #expect(manager.contains("B (b)"))
        #expect(!manager.contains("b1 ("))
        let plain = try run(words(task.id), project, as: "a2").message
        #expect(!plain.contains("Can be assigned to"))
        #expect(plain.contains("Fix"))
    }

    @Test func anAgentChangesStatusTitleAndDescriptionOfItsTask() throws {
        let project = try tempProject()
        let task = ProjectTask(title: "Fix", agentID: "a2")
        try store(project, [task])

        let result = try run(words(task.id, "status", "inProgress"), project, as: "a2")
        #expect(result.changed)
        _ = try run(words(task.id, "title", "Fix", "the", "bug"), project, as: "a2")
        _ = try run(words(task.id, "description", "Details"), project, as: "a2")
        let saved = try ProjectTaskStore.load(project: project).first!
        #expect(saved.status == .inProgress)
        #expect(saved.title == "Fix the bug")
        #expect(saved.description == "Details")
    }

    @Test func plainAgentsCannotReassign() throws {
        let project = try tempProject()
        let task = ProjectTask(title: "Fix", agentID: "a2")
        try store(project, [task])

        #expect(throws: ProjectTaskError.forbidden) { try run(words(task.id, "assign", "-"), project, as: "a2") }
        #expect(throws: ProjectTaskError.forbidden) { try run(words(task.id, "room", "b"), project, as: "a2") }
    }

    @Test func aLeadAssignsWithinItsRoomAndAManagerAnywhere() throws {
        let project = try tempProject()
        let task = ProjectTask(title: "Fix", roomID: "a")
        try store(project, [task])

        _ = try run(words(task.id, "assign", "a2"), project, as: "a1")
        #expect(try ProjectTaskStore.load(project: project).first?.agentID == "a2")
        #expect(throws: ProjectTaskError.agentNotInRoom(agentID: "b1", roomID: "a")) {
            try run(words(task.id, "assign", "b1"), project, as: "pm")
        }
        // Moving to another room is refused while the agent is not in it, and nothing changes.
        #expect(throws: ProjectTaskError.agentNotInRoom(agentID: "a2", roomID: "b")) {
            try run(words(task.id, "room", "b"), project, as: "pm")
        }
        #expect(throws: ProjectTaskError.unknownRoom("nope")) { try run(words(task.id, "room", "nope"), project, as: "pm") }
        #expect(try ProjectTaskStore.load(project: project).first?.roomID == "a")
        _ = try run(words(task.id, "assign", "-"), project, as: "pm")
        _ = try run(words(task.id, "room", "b"), project, as: "pm")
        let moved = try ProjectTaskStore.load(project: project).first!
        #expect(moved.roomID == "b")
        #expect(moved.agentID == nil)
        _ = try run(words(task.id, "assign", "b1"), project, as: "pm")
        #expect(try ProjectTaskStore.load(project: project).first?.agentID == "b1")
        _ = try run(words(task.id, "assign", "-"), project, as: "pm")
        #expect(try ProjectTaskStore.load(project: project).first?.agentID == nil)
    }

    @Test func candidatesShowPausedAgents() throws {
        let project = try tempProject()
        let task = ProjectTask(title: "Fix", roomID: "a")
        try store(project, [task])
        var roster = roster
        roster.agents[1].isPaused = true
        let message = try ProjectTaskCommand.run(text: words(task.id), project: project, roster: roster,
                                                 caller: roster.agents[0]).message
        #expect(message.contains("a2 (QA"))
        #expect(message.contains("paused"))
    }

    @Test func staleBindingsAreDroppedBeforeAChange() throws {
        let project = try tempProject()
        // The task's agent is gone from the roster; a status change still goes through.
        let task = ProjectTask(title: "Fix", roomID: "a", agentID: "a2")
        try store(project, [task])
        var smaller = roster
        smaller.agents.removeAll { $0.id == "a2" }
        _ = try ProjectTaskCommand.run(text: words(task.id, "status", "done"), project: project, roster: smaller,
                                       caller: smaller.agents[0])
        #expect(try ProjectTaskStore.load(project: project).first?.agentID == nil)
    }

    @Test func badInputIsExplained() throws {
        let project = try tempProject()
        let task = ProjectTask(title: "Fix", agentID: "a2")
        try store(project, [task])

        #expect(throws: ProjectTaskCommandError.self) { try run("not json", project, as: "a2") }
        #expect(throws: ProjectTaskCommandError.self) { try run(words(task.id, "status", "later"), project, as: "a2") }
        #expect(throws: ProjectTaskCommandError.self) { try run(words(task.id, "dance"), project, as: "a2") }
        #expect(throws: ProjectTaskError.emptyTitle) { try run(words(task.id, "title"), project, as: "a2") }
        #expect(throws: ProjectTaskError.forbidden) {
            try ProjectTaskCommand.run(text: words(), project: project, roster: roster,
                                       caller: agent("ghost", room: "a"))
        }
    }
}
