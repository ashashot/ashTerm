import Foundation
import Testing
@testable import AshCore

/// Checks for the delegation gates: the auto mode must keep simple tasks on a single
/// agent, team mode must allow children of any task, and the depth, parallel and budget
/// limits must refuse the overflow with a clear message.
@Suite struct DelegationPolicyTests {
    private func withProject(_ mode: String?, _ body: (String, Roster) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let key = "delegationMode:" + url.path
        if let mode { UserDefaults.standard.set(mode, forKey: key) }
        defer {
            UserDefaults.standard.removeObject(forKey: key)
            try? FileManager.default.removeItem(at: url)
        }
        let agents = [RoomAgent(id: "lead", name: "lead", roleID: "qa", presetID: "claude", directory: "/p", roomID: "a")]
        var roster = Roster(rooms: [Room(id: "a", name: "A")], agents: agents)
        roster.appoint(agents[0])
        try body(url.path, roster)
    }
    private func run(_ args: [String], _ project: String, _ roster: Roster) throws -> (message: String, changed: Bool) {
        let text = String(decoding: try JSONEncoder().encode(args), as: UTF8.self)
        return try ProjectTaskCommand.run(text: text, project: project, roster: roster, caller: roster.agents[0])
    }
    private func brief(_ goal: String) -> String {
        let value: [String: Any] = ["goal": goal, "roleID": "qa", "acceptance": ["Verified"]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }
    private func save(_ task: ProjectTask, _ project: String, _ roster: Roster) throws {
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
    }

    @Test func complexityClassifiesWording() throws {
        let simple = ProjectTask(title: "Fix the wording of the label", description: "Rename one caption.", roomID: "a")
        let complex = ProjectTask(title: "Refactor the session protocol", description: "Design a safer concurrency layout.", roomID: "a")
        #expect(ProjectTaskCommand.complexity(of: simple) == .simple)
        #expect(ProjectTaskCommand.complexity(of: complex) == .complex)
    }

    @Test func autoModeRejectsChildOfSimpleTask() throws {
        try withProject(nil) { project, roster in
            let parent = ProjectTask(title: "Fix the wording of the label", description: "Rename one caption.", roomID: "a")
            try save(parent, project, roster)
            do {
                _ = try run([parent.id, "child", brief("Rename caption")], project, roster)
                Issue.record("Auto mode accepted a child of a simple task.")
            } catch let error as ProjectTaskError {
                #expect(error.localizedDescription.contains("one agent does it"))
            }
            #expect(try ProjectTaskStore.load(project: project).allSatisfy { $0.parentID == nil })
        }
    }

    @Test func autoModeAllowsChildOfComplexTask() throws {
        try withProject(nil) { project, roster in
            let parent = ProjectTask(title: "Refactor the session protocol",
                                     description: "Design a safer concurrency layout for the sessions.", roomID: "a")
            try save(parent, project, roster)
            #expect(try run([parent.id, "child", brief("Draft the protocol")], project, roster).changed)
        }
    }

    @Test func teamModeAllowsChildOfSimpleTask() throws {
        try withProject("team") { project, roster in
            let parent = ProjectTask(title: "Fix the wording of the label", description: "Rename one caption.", roomID: "a")
            try save(parent, project, roster)
            #expect(try run([parent.id, "child", brief("Rename caption")], project, roster).changed)
        }
    }

    @Test func depthLimitStopsThirdGeneration() throws {
        try withProject("team") { project, roster in
            let root = ProjectTask(title: "Refactor the protocol", roomID: "a")
            try save(root, project, roster)
            _ = try run([root.id, "child", brief("First")], project, roster)
            let first = try #require(ProjectTaskStore.load(project: project).first { $0.title == "First" })
            _ = try run([first.id, "child", brief("Second")], project, roster)
            let second = try #require(ProjectTaskStore.load(project: project).first { $0.title == "Second" })
            do {
                _ = try run([second.id, "child", brief("Third")], project, roster)
                Issue.record("The depth limit did not stop the third generation.")
            } catch let error as ProjectTaskError {
                #expect(error.localizedDescription.contains("depth limit"))
            }
        }
    }

    @Test func parallelLimitRefusesThirdRunningChild() throws {
        try withProject("team") { project, roster in
            let parent = ProjectTask(title: "Refactor the protocol", roomID: "a")
            try save(parent, project, roster)
            for name in ["One", "Two", "Three"] {
                _ = try run([parent.id, "child", brief(name)], project, roster)
            }
            let children = try ProjectTaskStore.load(project: project).filter { $0.parentID == parent.id }
            #expect(children.count == 3)
            for child in children.prefix(2) {
                _ = try run([child.id, "status", "inProgress"], project, roster)
            }
            let third = try #require(children.last)
            do {
                _ = try run([third.id, "status", "inProgress"], project, roster)
                Issue.record("The parallel limit accepted a third running child.")
            } catch let error as ProjectTaskError {
                #expect(error.localizedDescription.contains("in progress already"))
            }
        }
    }

    @Test func exhaustedBudgetBlocksNewChild() throws {
        try withProject("team") { project, roster in
            let parent = ProjectTask(title: "Refactor the protocol", roomID: "a")
            try save(parent, project, roster)
            let defaults = UserDefaults.standard
            defaults.set(1.0, forKey: TaskBudgetTree.limitKey(project, parent.id))
            defaults.set(1.0, forKey: TaskBudgetTree.spendKey(project, parent.id))
            defer {
                defaults.removeObject(forKey: TaskBudgetTree.limitKey(project, parent.id))
                defaults.removeObject(forKey: TaskBudgetTree.spendKey(project, parent.id))
            }
            do {
                _ = try run([parent.id, "child", brief("New")], project, roster)
                Issue.record("An exhausted budget did not block the child.")
            } catch let error as ProjectTaskError {
                #expect(error.localizedDescription.contains("used up"))
            }
        }
    }
}
