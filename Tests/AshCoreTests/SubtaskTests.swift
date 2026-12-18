import Foundation
import Testing
@testable import AshCore

@Suite struct SubtaskTests {
    private func withProject(_ body: (String, Roster) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        UserDefaults.standard.set("team", forKey: "delegationMode:" + url.path)
        defer {
            UserDefaults.standard.removeObject(forKey: "delegationMode:" + url.path)
            try? FileManager.default.removeItem(at: url)
        }
        let agents = [RoomAgent(id: "lead", name: "lead", roleID: "qa", presetID: "claude", directory: "/p", roomID: "a"),
                      RoomAgent(id: "worker", name: "worker", roleID: "qa", presetID: "claude", directory: "/p", roomID: "a"),
                      RoomAgent(id: "outsider", name: "outsider", roleID: "qa", presetID: "claude", directory: "/p", roomID: "b")]
        var roster = Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")], agents: agents)
        roster.appoint(agents[0])
        try body(url.path, roster)
    }
    private func run(_ args: [String], _ project: String, _ roster: Roster, _ caller: Int = 0) throws -> (message: String, changed: Bool) {
        let text = String(decoding: try JSONEncoder().encode(args), as: UTF8.self)
        return try ProjectTaskCommand.run(text: text, project: project, roster: roster, caller: roster.agents[caller])
    }
    private func brief(_ goal: String, dependencies: [String] = []) -> String {
        let value: [String: Any] = ["goal": goal, "roleID": "qa", "acceptance": ["Verified"], "dependencyIDs": dependencies]
        return String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }
    @Test func creationAndAccess() throws {
        try withProject { project, roster in
            let parent = ProjectTask(title: "Parent", roomID: "a", agentID: "worker")
            try ProjectTaskStore.save(parent, project: project, roster: roster, caller: nil, creating: true)
            #expect(throws: ProjectTaskError.forbidden) { try run([parent.id, "child", brief("No")], project, roster, 1) }
            #expect(throws: ProjectTaskError.notFound(parent.id)) { try run([parent.id, "child", brief("No")], project, roster, 2) }
            #expect(try run([parent.id, "child", brief("Child")], project, roster).changed)
            let tasks = try ProjectTaskStore.load(project: project)
            let child = try #require(tasks.first { $0.parentID == parent.id })
            #expect(child.title == "Child")
            #expect(child.roomID == "a")
            #expect(child.roleID == "qa")
            #expect(try run([parent.id], project, roster).message.contains(child.id))
            #expect(throws: ProjectTaskError.self) { try run([parent.id, "child", brief("Bad", dependencies: ["missing"])], project, roster) }
        }
    }
    @Test func dependenciesGateProgressAndParentCompletion() throws {
        try withProject { project, roster in
            let parent = ProjectTask(title: "Parent", roomID: "a")
            try ProjectTaskStore.save(parent, project: project, roster: roster, caller: nil, creating: true)
            _ = try run([parent.id, "child", brief("First")], project, roster)
            let first = try #require(ProjectTaskStore.load(project: project).first { $0.title == "First" })
            _ = try run([parent.id, "child", brief("Second", dependencies: [first.id])], project, roster)
            let second = try #require(ProjectTaskStore.load(project: project).first { $0.title == "Second" })
            #expect(throws: ProjectTaskError.self) { try run([second.id, "status", "inProgress"], project, roster) }
            #expect(throws: ProjectTaskError.self) { try run([second.id, "status", "done"], project, roster) }
            #expect(throws: ProjectTaskError.self) { try run([parent.id, "status", "done"], project, roster) }
            _ = try run([first.id, "status", "done"], project, roster)
            _ = try run([second.id, "status", "inProgress"], project, roster)
            _ = try run([second.id, "status", "done"], project, roster)
            _ = try run([parent.id, "status", "done"], project, roster)
            #expect(try ProjectTaskStore.load(project: project).first { $0.id == parent.id }?.status == .done)
        }
    }
    @Test func reportsPersistAndRejectUnauthorizedOrEmpty() throws {
        try withProject { project, roster in
            let task = ProjectTask(title: "Work", roomID: "a", agentID: "worker")
            try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
            let report = #"{"result":"Completed","changedFiles":["a.swift"],"checks":["swift test"],"errors":[],"blockers":[]}"#
            #expect(throws: ProjectTaskError.notFound(task.id)) { try run([task.id, "report", report], project, roster, 2) }
            #expect(throws: ProjectTaskCommandError.self) { try run([task.id, "report", #"{"result":" ","changedFiles":[],"checks":[],"errors":[],"blockers":[]}"#], project, roster, 1) }
            _ = try run([task.id, "report", report], project, roster, 1)
            let saved = try #require(ProjectTaskStore.load(project: project).first)
            #expect(saved.result?.hasPrefix("Completed") == true)
            #expect(saved.result?.contains("swift test") == true)
            #expect(try run([task.id], project, roster, 1).message.contains("a.swift"))
        }
    }

    @Test func assigneeSeesWhatItWaitsForAndItsResult() throws {
        try withProject { project, roster in
            let parent = ProjectTask(title: "Parent", roomID: "a")
            try ProjectTaskStore.save(parent, project: project, roster: roster, caller: nil, creating: true)
            _ = try run([parent.id, "child", brief("First")], project, roster)
            let first = try #require(ProjectTaskStore.load(project: project).first { $0.title == "First" })
            _ = try run([parent.id, "child", brief("Second", dependencies: [first.id])], project, roster)
            let second = try #require(ProjectTaskStore.load(project: project).first { $0.title == "Second" })
            _ = try run([second.id, "assign", "worker"], project, roster)
            // The worker cannot open the first task itself.
            #expect(throws: ProjectTaskError.notFound(first.id)) { try run([first.id], project, roster, 1) }
            #expect(try run([], project, roster, 1).message.hasSuffix("waits for " + first.id))
            #expect(try run([second.id], project, roster, 1).message.contains("Waits for: \(first.id) (First)"))
            _ = try run([first.id, "report", #"{"result":"Branch feature/x"}"#], project, roster)
            _ = try run([first.id, "status", "done"], project, roster)
            let ready = try run([second.id], project, roster, 1).message
            #expect(!ready.contains("Waits for"))
            #expect(ready.contains("Result of \(first.id) (First):\nBranch feature/x"))
            #expect(try !run([], project, roster, 1).message.contains("waits for"))
        }
    }

    @Test func reportWithoutChecksSaysSo() throws {
        try withProject { project, roster in
            let task = ProjectTask(title: "Work", roomID: "a", agentID: "worker")
            try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
            _ = try run([task.id, "report", #"{"result":"Done"}"#], project, roster, 1)
            #expect(try ProjectTaskStore.load(project: project).first?.result == "Done\n\nPerformed checks:\n- none reported")
        }
    }

    @Test func userIsNotHeldBack() throws {
        try withProject { project, roster in
            let parent = ProjectTask(title: "Parent", roomID: "a")
            try ProjectTaskStore.save(parent, project: project, roster: roster, caller: nil, creating: true)
            _ = try run([parent.id, "child", brief("Child")], project, roster)
            var closed = try #require(ProjectTaskStore.load(project: project).first { $0.id == parent.id })
            closed.status = .done
            try ProjectTaskStore.save(closed, project: project, roster: roster, caller: nil, creating: false)
            #expect(throws: ProjectTaskError.self) { try run([parent.id, "child", brief("Late")], project, roster) }
        }
    }

    @Test func unknownRoleIsRefused() throws {
        try withProject { project, roster in
            let parent = ProjectTask(title: "Parent", roomID: "a")
            try ProjectTaskStore.save(parent, project: project, roster: roster, caller: nil, creating: true)
            let json = #"{"goal":"X","roleID":"nobody","acceptance":["ok"]}"#
            #expect(throws: ProjectTaskCommandError.self) { try run([parent.id, "child", json], project, roster) }
            #expect(throws: ProjectTaskCommandError.self) { try run([parent.id, "child", #"{"goal":"X"}"#], project, roster) }
        }
    }

    @Test func subtasksAreDeliveredInOrderAndReportedToTheParent() throws {
        var parent = ProjectTask(title: "Parent", roomID: "a", agentID: "lead", status: .inProgress)
        var first = ProjectTask(title: "First", roomID: "a", agentID: "worker")
        first.parentID = parent.id
        var second = ProjectTask(title: "Second", roomID: "a", agentID: "worker", dependencies: [first.id])
        second.parentID = parent.id
        let agents = ["lead", "worker"].map {
            RoomAgent(id: $0, name: $0, roleID: "backend", presetID: "claude", directory: "/p", sessionID: $0, roomID: "a")
        }
        let roster = Roster(rooms: [Room(id: "a", name: "A")], agents: agents)
        var delivery = ProjectTaskDelivery()
        delivery.update([parent, first, second], roster: roster)
        _ = delivery.takeNotice(for: agents[0])
        #expect(delivery.takeNotice(for: agents[1])?.contains(second.id) == false)

        first.status = .blocked
        delivery.update([parent, first, second], roster: roster)
        #expect(delivery.takeNotice(for: agents[0])?.contains("Blocked subtasks: " + first.id) == true)
        #expect(!delivery.hasPending(for: agents[0]))

        first.status = .done
        delivery.update([parent, first, second], roster: roster)
        #expect(delivery.takeNotice(for: agents[1])?.contains(second.id) == true)
        #expect(!delivery.hasPending(for: agents[0]))

        second.status = .done
        delivery.update([parent, first, second], roster: roster)
        #expect(delivery.takeNotice(for: agents[0])?.contains("All subtasks are done for: " + parent.id) == true)
        delivery.update([parent, first, second], roster: roster)
        #expect(!delivery.hasPending(for: agents[0]))
        parent.status = .done
        delivery.update([parent, first, second], roster: roster)
        #expect(!delivery.hasPending(for: agents[0]))
    }

    @Test func budgetIsSharedWithParents() {
        let root = ProjectTask(title: "Root")
        var child = ProjectTask(title: "Child"), other = ProjectTask(title: "Other")
        child.parentID = root.id
        other.parentID = root.id
        let tree = TaskBudgetTree(tasks: [root, child, other])
        #expect(tree.inclusive([child.id: 1, other.id: 2]) == [child.id: 1, other.id: 2, root.id: 3])
        // An agent on both the parent and the child: each charge reaches the parent once.
        #expect(tree.inclusive([child.id: 1, root.id: 1]) == [child.id: 1, root.id: 2])
        #expect(TaskBudgetTree.spendKey("a", "1") != TaskBudgetTree.spendKey("b", "1"))
    }

    @Test func taskSentBackTwiceGoesToAStrongerModel() throws {
        try withProject { project, _ in
            let agents = [("light", "haiku"), ("mid", "sonnet"), ("top", "opus"), ("designer", "opus")].map { name, model in
                RoomAgent(id: name, name: name, roleID: name == "designer" ? "designer" : "backend", presetID: "claude",
                          model: model, directory: "/p", roomID: "a")
            }
            let roster = Roster(rooms: [Room(id: "a", name: "A")], agents: agents)
            let task = ProjectTask(title: "Work", roomID: "a", agentID: "light")
            try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
            func sendBack() throws -> String? {
                var current = try #require(ProjectTaskStore.load(project: project).first)
                current.status = .done
                try ProjectTaskStore.save(current, project: project, roster: roster, caller: nil, creating: false)
                current = try #require(ProjectTaskStore.load(project: project).first).requestingChanges("Again")
                try ProjectTaskStore.save(current, project: project, roster: roster, caller: nil, creating: false)
                return try ProjectTaskStore.load(project: project).first?.agentID
            }
            #expect(try sendBack() == "light")
            #expect(try sendBack() == "top")
            #expect(try sendBack() == "top")
        }
    }
}

@Suite struct OrchestratorRoleTests {
    /// The example in the manager's instructions must be one the command accepts.
    @Test func exampleBriefIsValid() throws {
        let role = try #require(RoleCatalog.role(id: ProjectTaskStore.managerRoleID))
        let start = try #require(role.instructions.firstIndex(of: "{"))
        let end = try #require(role.instructions.lastIndex(of: "}"))
        let brief = try JSONDecoder().decode(TaskBrief.self, from: Data(role.instructions[start...end].utf8))
        #expect(RoleCatalog.role(id: brief.roleID) != nil)
        #expect(!brief.acceptance.isEmpty)
        #expect(role.estimatedInstructionTokens <= 1200)
    }
}
