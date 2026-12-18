import Foundation
import Testing
@testable import AshCore

@Suite struct TaskRecommendationTests {
    private func tempProject() throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-task-recommendation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    private func agent(_ name: String, model: String?, preset: String = "claude", role: String = "developer",
                       room: String = "a") -> RoomAgent {
        RoomAgent(id: name, name: name, roleID: role, presetID: preset, model: model, directory: "/p", roomID: room)
    }

    /// Room a: lead (opus, leads the room), son (sonnet), opa (opus); pm manages from room b.
    private var roster: Roster {
        var roster = Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")],
                            agents: [agent("lead", model: "opus"), agent("son", model: "sonnet"), agent("opa", model: "opus"),
                                     agent("pm", model: "opus", role: ProjectTaskStore.managerRoleID, room: "b")])
        roster.appoint(roster.agents[0])
        return roster
    }

    private func details(_ task: ProjectTask, others: [ProjectTask] = [], roster: Roster? = nil,
                         as name: String = "lead") throws -> String {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = roster ?? self.roster
        for item in [task] + others {
            try ProjectTaskStore.save(item, project: project, roster: roster, caller: nil, creating: true)
        }
        let words = String(data: try JSONEncoder().encode([task.id]), encoding: .utf8)!
        return try ProjectTaskCommand.run(text: words, project: project, roster: roster,
                                          caller: roster.agents.first { $0.id == name }!).message
    }

    private func recommended(_ text: String) -> String? {
        text.split(separator: "\n").first { $0.hasPrefix("Recommended:") }.map(String.init)
    }

    @Test func complexityFollowsTheWording() {
        #expect(ProjectTaskCommand.complexity(of: ProjectTask(title: "Fix typo in the README")) == .simple)
        #expect(ProjectTaskCommand.complexity(of: ProjectTask(title: "Refactor the mailbox to avoid a race condition")) == .complex)
        #expect(ProjectTaskCommand.complexity(of: ProjectTask(title: "Оптимизировать архитектуру хранения")) == .complex)
        #expect(ProjectTaskCommand.complexity(of: ProjectTask(title: "Task", description: String(repeating: "word ", count: 150))) == .complex)
        #expect(ProjectTaskCommand.complexity(of: ProjectTask(title: "Unblock the button")) == .simple)
    }

    @Test func simpleTasksGoToSonnet() throws {
        let task = ProjectTask(title: "Change the label color", roomID: "a")
        let line = try #require(recommended(try details(task)))
        #expect(line.hasPrefix("Recommended: son (simple task, balanced model, 0 open tasks)"))
        #expect(line.hasSuffix("apply with: ashterm tasks \(task.id) assign son"))
    }

    @Test func complexTasksGoToOpus() throws {
        let task = ProjectTask(title: "Refactor the protocol for concurrency", roomID: "a")
        let line = try #require(recommended(try details(task)))
        #expect(line.hasPrefix("Recommended: lead (complex task, strong model, 0 open tasks)"))
    }

    @Test func busyAgentsLoseToFreeOnes() throws {
        let task = ProjectTask(title: "Refactor the protocol for concurrency", roomID: "a")
        let busy = (0..<2).map { ProjectTask(title: "Busy \($0)", roomID: "a", agentID: "lead") }
        let done = ProjectTask(title: "Old", roomID: "a", agentID: "opa", status: .done)
        let line = try #require(recommended(try details(task, others: busy + [done])))
        #expect(line.hasPrefix("Recommended: opa (complex task, strong model, 0 open tasks)"))
    }

    @Test func pausedAgentsAndManagersAreLeftOut() throws {
        var roster = roster
        roster.agents[1].isPaused = true
        let task = ProjectTask(title: "Fix typo", roomID: nil)
        let line = try #require(recommended(try details(task, roster: roster, as: "pm")))
        #expect(!line.contains("son"))
        #expect(!line.contains("pm ("))
    }

    @Test func theCurrentBestAssigneeIsKept() throws {
        let task = ProjectTask(title: "Fix typo", roomID: "a", agentID: "son")
        #expect(recommended(try details(task)) == "Recommended: keep son (simple task, balanced model, 0 open tasks)")
    }

    @Test func nothingIsRecommendedForDoneTasksOrPlainAgents() throws {
        #expect(recommended(try details(ProjectTask(title: "Fix typo", roomID: "a", status: .done))) == nil)
        #expect(recommended(try details(ProjectTask(title: "Fix typo", roomID: "a", agentID: "son"), as: "son")) == nil)
    }

    @Test func detailsDoNotAssignAnything() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = roster
        let task = ProjectTask(title: "Fix typo", roomID: "a")
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
        let words = String(data: try JSONEncoder().encode([task.id]), encoding: .utf8)!
        let result = try ProjectTaskCommand.run(text: words, project: project, roster: roster,
                                                caller: roster.agents[0])
        #expect(!result.changed)
        #expect(try ProjectTaskStore.load(project: project).first?.agentID == nil)
    }
}
