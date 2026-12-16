import AshCore
import Foundation
import Testing

@Suite struct ProjectTaskDeliveryTests {
    private let lead = RoomAgent(name: "lead", roleID: "backend", presetID: "claude", directory: "/tmp")
    private let worker = RoomAgent(name: "worker", roleID: "qa", presetID: "claude", directory: "/tmp")
    private let manager = RoomAgent(name: "manager", roleID: "project-manager", presetID: "claude", directory: "/tmp")

    @Test func managerAssignsAndAgentCompletes() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: project) }
        let roster = Roster(agents: [manager, worker])
        let task = ProjectTask(title: "Never type this into a terminal", description: "Private text")
        var delivery = ProjectTaskDelivery()
        try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: nil, creating: true)
        delivery.update(try ProjectTaskStore.load(project: project.path), roster: roster)
        let pending = delivery.takeNotice(for: manager)
        let notice = try #require(pending)
        #expect(notice.contains(task.id))
        #expect(!notice.contains(task.title))
        #expect(!notice.contains(task.description))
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
        try change("status", "inProgress", as: worker)
        #expect(!delivery.hasPending(for: worker))
        try change("status", "done", as: worker)
        #expect(!delivery.hasPending(for: manager))
        #expect(!delivery.hasPending(for: worker))
        try change("status", "todo", as: worker)
        #expect(delivery.hasPending(for: worker))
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
}
