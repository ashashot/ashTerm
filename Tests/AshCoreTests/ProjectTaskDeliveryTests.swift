import AshCore
import Foundation
import Testing

@Suite struct ProjectTaskDeliveryTests {
    private let lead = RoomAgent(name: "lead", roleID: "backend", presetID: "claude", directory: "/tmp")
    private let worker = RoomAgent(name: "worker", roleID: "qa", presetID: "claude", directory: "/tmp")
    private let manager = RoomAgent(name: "manager", roleID: "project-manager", presetID: "claude", directory: "/tmp")

    @Test func managerAssignsAndAgentCompletes() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Metadata is written only into a project that exists (ProjectAvailability).
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project) }
        var roster = Roster(agents: [manager, worker])
        roster.appoint(manager)
        let task = ProjectTask(title: "Never type this into a terminal", description: "Private text")
        var delivery = ProjectTaskDelivery()
        delivery.update([], roster: roster)
        try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: nil, creating: true)
        delivery.update(try ProjectTaskStore.load(project: project.path), roster: roster)
        let pending = delivery.takeNotice(for: manager)
        let notice = try #require(pending)
        #expect(notice.contains(task.id))
        #expect(!notice.contains(task.title))
        #expect(!notice.contains(task.description))
        #expect(!notice.contains("Tasks created or updated"))
        #expect(!delivery.hasPending(for: worker))

        func change(_ field: String, _ value: String, as caller: RoomAgent) throws {
            let text = String(decoding: try JSONEncoder().encode([task.id, field, value]), as: UTF8.self)
            let result = try ProjectTaskCommand.run(text: text, project: project.path, roster: roster, caller: caller)
            #expect(result.changed)
            delivery.update(try ProjectTaskStore.load(project: project.path), roster: roster)
        }
        try change("assign", worker.name, as: manager)
        let assignment = delivery.takeNotice(for: worker)
        #expect(assignment?.contains(task.id) == true)
        #expect(delivery.takeNotice(for: manager)?.contains(task.id) == true)
        try change("status", "inProgress", as: worker)
        #expect(!delivery.hasPending(for: worker))
        #expect(delivery.takeNotice(for: manager)?.contains(task.id) == true)
        try change("result", "Private result", as: worker)
        let resultNotice = delivery.takeNotice(for: manager)
        #expect(resultNotice?.contains(task.id) == true)
        #expect(resultNotice?.contains("Private result") == false)
        try change("status", "done", as: worker)
        #expect(delivery.takeNotice(for: manager)?.contains(task.id) == true)
        delivery.update(try ProjectTaskStore.load(project: project.path), roster: roster)
        #expect(!delivery.hasPending(for: manager))
        #expect(!delivery.hasPending(for: worker))
        try change("status", "todo", as: worker)
        #expect(delivery.hasPending(for: worker))
    }

    @Test func roomLeadsReceiveChangesWithinTheirScope() {
        var roster = Roster(agents: [lead, worker, manager])
        roster.appoint(lead)
        let otherRoom = Room(name: "Other")
        roster.rooms.append(otherRoom)
        roster.agents[2].roomID = otherRoom.id
        let existing = ProjectTask(title: "Existing", roomID: otherRoom.id, status: .done)
        var scoped = ProjectTask(title: "Room task", agentID: worker.id)
        var global = ProjectTask(title: "Project task", status: .blocked)
        var delivery = ProjectTaskDelivery()
        delivery.update([existing], roster: roster)
        #expect(!delivery.hasPending(for: manager))

        delivery.update([existing, scoped, global], roster: roster)
        let leadNotice = delivery.takeNotice(for: lead)
        #expect(leadNotice?.contains(scoped.id) == true)
        #expect(leadNotice?.contains(global.id) == true)
        let managerNotice = delivery.takeNotice(for: manager)
        #expect(managerNotice?.contains(global.id) == true)
        #expect(managerNotice?.contains(scoped.id) == false)
        #expect(delivery.takeNotice(for: worker)?.contains(scoped.id) == true)

        scoped.description = "Edited"
        global.updatedAt = .distantFuture
        delivery.update([existing, scoped, global], roster: roster)
        #expect(delivery.takeNotice(for: lead)?.contains(scoped.id) == true)
        #expect(!delivery.hasPending(for: manager))
        #expect(!delivery.hasPending(for: worker))

        scoped.status = .done
        delivery.update([existing, scoped, global], roster: roster)
        roster.appoint(worker)
        delivery.update([existing, scoped, global], roster: roster)
        #expect(!delivery.hasPending(for: lead))
        #expect(delivery.takeNotice(for: worker)?.contains(scoped.id) == true)
    }

    @Test func sameSessionGetsOneNoticeAndNewSessionPicksUpOpenWork() {
        var roster = Roster(agents: [worker])
        var delivery = ProjectTaskDelivery()
        let tasks = ["First", "Second"].map { ProjectTask(title: $0, agentID: worker.id) }
        roster.attach(worker.id, to: "original", keepingConversation: false)
        delivery.update(tasks, roster: roster)
        let notice = delivery.takeNotice(for: roster.agents[0])
        for task in tasks {
            #expect(notice?.contains(task.id) == true)
        }
        roster.agents[0].inboxRead = 20
        delivery.update(tasks, roster: roster)
        #expect(!delivery.hasPending(for: worker))
        roster.attach(worker.id, to: "replacement", keepingConversation: false)
        delivery.update(tasks, roster: roster)
        #expect(delivery.hasPending(for: roster.agents[0]))
    }

    @Test func queuedNoticesFollowRosterAndAssignmentChanges() {
        var roster = Roster(agents: [lead, worker])
        var delivery = ProjectTaskDelivery()
        var task = ProjectTask(title: "Review")
        delivery.update([task], roster: roster)
        #expect(!delivery.hasPending(for: lead))
        roster.appoint(lead)
        delivery.update([task], roster: roster)
        #expect(delivery.hasPending(for: lead))
        roster.agents.append(manager)
        delivery.update([task], roster: roster)
        #expect(!delivery.hasPending(for: lead))
        #expect(delivery.hasPending(for: manager))
        task.agentID = worker.id
        delivery.update([task], roster: roster)
        #expect(!delivery.hasPending(for: manager))
        #expect(delivery.hasPending(for: worker))
        task.status = .done
        delivery.update([task], roster: roster)
        let cancelled = delivery.takeNotice(for: worker)
        #expect(cancelled == nil)
    }

    @Test func revisionsKeepAssignmentAndNotifyOnce() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Metadata is written only into a project that exists (ProjectAvailability).
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project) }
        let roster = Roster(agents: [worker])
        var task = ProjectTask(title: "Fix", description: "Original", agentID: worker.id, status: .done)
        task.result = "First result"
        #expect(throws: ProjectTaskError.invalidRevision) { try task.requestingChanges("   ") }
        try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: nil, creating: true)
        func command(_ args: [String]) throws -> String {
            let text = String(decoding: try JSONEncoder().encode([task.id] + args), as: UTF8.self)
            return try ProjectTaskCommand.run(text: text, project: project.path, roster: roster, caller: worker).message
        }
        _ = try command(["rework", "  Add coverage  "])
        let tasks = try ProjectTaskStore.load(project: project.path)
        let reopened = try #require(tasks.first)
        #expect(tasks.count == 1 && reopened.id == task.id)
        #expect(reopened.status == .todo && reopened.agentID == worker.id)
        #expect(reopened.result == nil && reopened.description == "Original")
        #expect(reopened.revisions?.last?.request == "Add coverage")
        #expect(throws: ProjectTaskError.invalidRevision) { try reopened.requestingChanges("Again") }
        var delivery = ProjectTaskDelivery()
        delivery.update(tasks, roster: roster)
        let queued = delivery.takeNotice(for: worker)
        let notice = try #require(queued)
        #expect(notice.contains(task.id) && !notice.contains("Add coverage"))
        delivery.update(tasks, roster: roster)
        #expect(!delivery.hasPending(for: worker))
        _ = try command(["result", "Second result"])
        _ = try command(["status", "done"])
        _ = try command(["rework", "Check layout"])
        let details = try command([])
        #expect(details.contains("First result") && details.contains("Second result"))
        #expect(details.contains("Check layout") && details.contains("Add coverage"))
        delivery.update(try ProjectTaskStore.load(project: project.path), roster: roster)
        #expect(delivery.hasPending(for: worker))
    }
}
