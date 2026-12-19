import Foundation
import Testing
@testable import AshCore

/// Auto-assignment of new tasks and auto-review of finished ones; both read UserDefaults
/// keyed by the project's path, so every test uses its own folder and clears its keys.
@Suite struct TaskAutomationTests {
    private final class Project {
        let path: String
        init(assign: Bool = false, review: Bool = false) throws {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("ashterm-task-automation-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            path = url.path
            UserDefaults.standard.set(assign, forKey: ProjectTaskStore.autoAssignKey + path)
            UserDefaults.standard.set(review, forKey: ProjectTaskStore.autoReviewKey + path)
        }
        deinit {
            UserDefaults.standard.removeObject(forKey: ProjectTaskStore.autoAssignKey + path)
            UserDefaults.standard.removeObject(forKey: ProjectTaskStore.autoReviewKey + path)
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private func agent(_ name: String, role: String, model: String? = "sonnet", room: String = "a") -> RoomAgent {
        RoomAgent(id: name, name: name, roleID: role, presetID: "claude", model: model, directory: "/p", roomID: room)
    }

    /// Room a: lead (architect, opus, leads), dev (backend, sonnet), art (designer), qa (qa);
    /// room b: other (backend); pm manages from b.
    private var roster: Roster {
        var roster = Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")],
                            agents: [agent("lead", role: "architect", model: "opus"), agent("dev", role: "backend"),
                                     agent("art", role: "дизайнер"), agent("qa", role: "qa"),
                                     agent("other", role: "backend", room: "b"),
                                     agent("pm", role: ProjectTaskStore.managerRoleID, room: "b")])
        roster.appoint(roster.agents[0])
        return roster
    }

    private func create(_ task: ProjectTask, _ project: Project, roster: Roster? = nil, as name: String? = nil) throws -> ProjectTask {
        let roster = roster ?? self.roster
        let caller = name.flatMap { name in roster.agents.first { $0.id == name } }
        try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: caller, creating: true)
        return try #require(ProjectTaskStore.load(project: project.path).first { $0.id == task.id })
    }

    private func finish(_ task: ProjectTask, _ project: Project, as name: String? = nil) throws -> [ProjectTask] {
        let roster = roster
        var done = try #require(ProjectTaskStore.load(project: project.path).first { $0.id == task.id })
        done.status = .done
        try ProjectTaskStore.save(done, project: project.path, roster: roster,
                                  caller: name.flatMap { name in roster.agents.first { $0.id == name } }, creating: false)
        return try ProjectTaskStore.load(project: project.path)
    }

    // MARK: - Running agents

    @Test func onlyRunningAgentsGetTasks() throws {
        let project = try Project(assign: true, review: true)
        func save(_ task: ProjectTask, active: Set<String>, creating: Bool = true) throws -> [ProjectTask] {
            try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: nil, creating: creating, active: active)
            return try ProjectTaskStore.load(project: project.path)
        }
        let first = ProjectTask(title: "Add an endpoint", roomID: "a")
        #expect(try save(first, active: ["lead"]).last?.agentID == "lead")
        // Nobody suitable runs: the task waits for the manager or lead.
        #expect(try save(ProjectTask(title: "Add an endpoint", roomID: "a"), active: ["art"]).last?.agentID == nil)
        #expect(try save(ProjectTask(title: "Add an endpoint", roomID: "a"), active: []).last?.agentID == nil)
        // The asked role is not running: another fit that runs takes it.
        #expect(try save(ProjectTask(title: "Add an endpoint", roomID: "a", roleID: "backend"), active: ["lead"]).last?.agentID == "lead")
        // A review goes to a running reviewer, or to nobody.
        var done = try #require(ProjectTaskStore.load(project: project.path).first)
        done.status = .done
        let review = try #require(save(done, active: ["lead"], creating: false).last)
        #expect(review.title.hasPrefix("Review:") && review.agentID == nil)
    }

    @Test func recommendationsNameRunningAgents() throws {
        let project = try Project()
        let task = try create(ProjectTask(title: "Fix typo", roomID: "a"), project)
        func details(_ active: Set<String>) throws -> String {
            try ProjectTaskCommand.run(text: "[\"\(task.id)\"]", project: project.path, roster: roster,
                                       caller: roster.agents[0], active: active).message
        }
        #expect(try details(["lead"]).contains("Recommended: lead"))
        #expect(try !details([]).contains("Recommended:"))
    }

    @Test func aReleasedTaskWaitsForARunningAgent() throws {
        let project = try Project(assign: true)
        var first = try create(ProjectTask(title: "Add an endpoint", roomID: "a"), project)
        let second = try create(ProjectTask(title: "Add a client", roomID: "a", dependencies: [first.id]), project)
        first.status = .done
        try ProjectTaskStore.save(first, project: project.path, roster: roster, caller: nil, creating: false, active: [])
        #expect(try ProjectTaskStore.load(project: project.path).first { $0.id == second.id }?.agentID == nil)
    }

    @Test func listsPutTheLatestFirst() throws {
        // The edits are later than everything else: a change does not move a task up.
        let json = """
            [{"id":"00000001","title":"first closed","description":"","status":"done",
              "createdAt":"2026-01-05T00:00:00Z","completedAt":"2026-01-06T00:00:00Z","updatedAt":"2026-01-20T00:00:00Z"},
             {"id":"00000002","title":"old","description":"","status":"inProgress",
              "createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-21T00:00:00Z"},
             {"id":"00000003","title":"last closed","description":"","status":"done",
              "createdAt":"2026-01-02T00:00:00Z","completedAt":"2026-01-07T00:00:00Z","updatedAt":"2026-01-07T00:00:00Z"},
             {"id":"00000004","title":"new","description":"","status":"todo",
              "createdAt":"2026-01-03T00:00:00Z","updatedAt":"2026-01-03T00:00:00Z"}]
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let tasks = try decoder.decode([ProjectTask].self, from: Data(json.utf8))
        #expect(tasks.sorted(by: ProjectTask.precedes).map(\.title) == ["new", "old", "last closed", "first closed"])
    }

    // MARK: - Assignment

    @Test func offByDefault() throws {
        let project = try Project()
        #expect(try create(ProjectTask(title: "Fix the parser", roomID: "a"), project).agentID == nil)
    }

    @Test func codeGoesToADeveloperNeverToTheDesigner() throws {
        let project = try Project(assign: true)
        #expect(try create(ProjectTask(title: "Fix the parser", roomID: "a"), project).agentID == "dev")
        // Even with the developer busy, the designer and QA do not get code.
        var roster = roster
        roster.agents[1].isPaused = true
        roster.agents[0].isPaused = true
        #expect(try create(ProjectTask(title: "Fix the lexer", roomID: "a"), project, roster: roster).agentID == nil)
    }

    @Test func designGoesToTheDesigner() throws {
        let project = try Project(assign: true)
        #expect(try create(ProjectTask(title: "Design the settings mockup", roomID: "a"), project).agentID == "art")
    }

    @Test func complexCodeGoesToTheStrongModel() throws {
        let project = try Project(assign: true)
        let task = ProjectTask(title: "Refactor the architecture for concurrency", roomID: "a")
        #expect(try create(task, project).agentID == "lead")
    }

    @Test func anExplicitAgentIsKept() throws {
        let project = try Project(assign: true)
        #expect(try create(ProjectTask(title: "Fix the parser", roomID: "a", agentID: "lead"), project).agentID == "lead")
    }

    @Test func taskRolePrefersAnAgentOfThatRole() throws {
        let project = try Project(assign: true)
        let roster = Roster(rooms: [Room(id: "a", name: "A")],
                            agents: [
                                RoomAgent(id: "adam", name: "Adam", roleID: "backend", presetID: "claude",
                                          model: "sonnet", directory: "/p", roomID: "a"),
                                RoomAgent(id: "zoe", name: "Zoe", roleID: "frontend", presetID: "claude",
                                          model: "sonnet", directory: "/p", roomID: "a"),
                            ])
        // Both suit code and fit equally, so "Adam" wins the default by name.
        let plain = try create(ProjectTask(title: "Fix the parser", roomID: "a"), project, roster: roster)
        #expect(plain.agentID == "adam")
        // Naming the frontend role sends the same kind of task to the frontend agent.
        let directed = try create(ProjectTask(title: "Fix the lexer", roomID: "a", roleID: "frontend"),
                                  project, roster: roster)
        #expect(directed.agentID == "zoe")
    }

    @Test func taskWaitsForItsDependencies() throws {
        let project = try Project(assign: true)
        let first = try create(ProjectTask(title: "Build the base", roomID: "a"), project)
        #expect(first.agentID != nil)
        // A task that depends on an open one is held, not assigned.
        var second = ProjectTask(title: "Build on the base", roomID: "a")
        second.dependencies = [first.id]
        let held = try create(second, project)
        #expect(held.agentID == nil)
    }

    @Test func completingADependencyReleasesTheTaskThatWaited() throws {
        let project = try Project(assign: true)
        let first = try create(ProjectTask(title: "Build the base", roomID: "a"), project)
        var second = ProjectTask(title: "Build on the base", roomID: "a")
        second.dependencies = [first.id]
        let held = try create(second, project)
        #expect(held.agentID == nil)
        // Closing the dependency releases the task that waited for it.
        var done = try #require(ProjectTaskStore.load(project: project.path).first { $0.id == first.id })
        done.status = .done
        try ProjectTaskStore.save(done, project: project.path, roster: roster, caller: nil, creating: false)
        let released = try #require(ProjectTaskStore.load(project: project.path).first { $0.id == second.id })
        #expect(released.agentID != nil)
    }

    @Test func aWorkerClosingADependencyReleasesTheNextTaskToTheBestAgent() throws {
        let project = try Project(assign: true)
        let first = try create(ProjectTask(title: "Build the base", roomID: "a"), project)
        // Design work never suits the developer who closes the first task. The missing id holds nothing.
        var second = ProjectTask(title: "Design the mockup", roomID: "a", dependencies: [first.id, "nonexistent"])
        second = try create(second, project)
        #expect(second.agentID == nil)
        let worker = RoomAgent(id: "worker", name: "worker", roleID: "backend", presetID: "claude", directory: "/p", roomID: "a")
        let designer = RoomAgent(id: "artist", name: "artist", roleID: "designer", presetID: "claude", directory: "/p", roomID: "a")
        let team = Roster(rooms: [Room(id: "a", name: "A")], agents: [worker, designer])
        var done = try #require(ProjectTaskStore.load(project: project.path).first { $0.id == first.id })
        done.agentID = worker.id
        try ProjectTaskStore.save(done, project: project.path, roster: team, caller: nil, creating: false)
        done.status = .done
        try ProjectTaskStore.save(done, project: project.path, roster: team, caller: worker, creating: false)
        let released = try #require(ProjectTaskStore.load(project: project.path).first { $0.id == second.id })
        #expect(released.agentID == designer.id)
    }

    @Test func amissingDependencyDoesNotHoldTheTask() throws {
        let project = try Project(assign: true)
        // A dependency that is gone does not stall the task.
        var task = ProjectTask(title: "Fix the parser", roomID: "a")
        task.dependencies = ["nonexistent"]
        let assigned = try create(task, project)
        #expect(assigned.agentID != nil)
    }

    @Test func equivalentAgentsShareWorkInProportionToProviderCapacity() throws {
        let project = try Project(assign: true)
        var roster = roster
        roster.agents[0].isPaused = true
        roster.agents += [
            RoomAgent(id: "codex", name: "Codex", roleID: "backend", presetID: "codex",
                      directory: "/p", roomID: "a"),
            RoomAgent(id: "codex-alt", name: "Codex Alt", roleID: "backend", presetID: "codex-full-access",
                      directory: "/p", roomID: "a")
        ]
        let capacity: [String: ProjectTaskCommand.ProviderCapacity] = [
            "claude": .init(provider: "Claude", weight: 1),
            "codex": .init(provider: "Codex", weight: 2),
            "codex-full-access": .init(provider: "Codex", weight: 2)
        ]

        // Sonnet and Codex have equal model fit for this task. Finish each assignment before
        // making another so the distribution depends on recent completions across both Codex presets.
        var counts: [String: Int] = [:]
        for _ in 0..<6 {
            let task = ProjectTask(title: "Refactor the parser", roomID: "a")
            try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: nil,
                                      creating: true, capacity: capacity)
            var saved = try #require(ProjectTaskStore.load(project: project.path).first { $0.id == task.id })
            let assignee = try #require(roster.agents.first { $0.id == saved.agentID })
            counts[assignee.presetID == "claude" ? "Claude" : "Codex", default: 0] += 1
            saved.status = .done
            try ProjectTaskStore.save(saved, project: project.path, roster: roster, caller: nil, creating: false)
        }
        #expect(counts == ["Claude": 2, "Codex": 4])
    }

    @Test func recommendationsSkipExhaustedProviders() throws {
        let project = try Project()
        let roster = roster
        let task = try create(ProjectTask(title: "Fix the parser", roomID: "a"), project)
        let capacity: [String: ProjectTaskCommand.ProviderCapacity] = ["claude": .init(provider: "Claude", weight: 0)]
        let words = String(decoding: try JSONEncoder().encode([task.id]), as: UTF8.self)
        let result = try ProjectTaskCommand.run(text: words, project: project.path, roster: roster,
                                                caller: roster.agents[0], capacity: capacity)
        #expect(!result.message.contains("Recommended:"))
    }

    @Test func aLeadsTaskStaysInItsRoom() throws {
        let project = try Project(assign: true)
        let task = try create(ProjectTask(title: "Fix the parser"), project, as: "lead")
        #expect(task.agentID == "dev")
    }

    @Test func aRoomTaskStaysInItsRoom() throws {
        let project = try Project(assign: true)
        #expect(try create(ProjectTask(title: "Fix the parser", roomID: "b"), project).agentID == "other")
    }

    @Test func onlyNewTasksAreAssigned() throws {
        let project = try Project()
        let task = try create(ProjectTask(title: "Fix the parser", roomID: "a"), project)
        UserDefaults.standard.set(true, forKey: ProjectTaskStore.autoAssignKey + project.path)
        var changed = task
        changed.title = "Fix the parser again"
        try ProjectTaskStore.save(changed, project: project.path, roster: roster, caller: nil, creating: false)
        #expect(try ProjectTaskStore.load(project: project.path).first?.agentID == nil)
    }

    @Test func aTaskKeptUnassignedWaitsForTheUser() throws {
        let project = try Project(assign: true)
        let first = try create(ProjectTask(title: "First step", agentID: "dev"), project)
        var task = try create(ProjectTask(title: "Fix the parser", roomID: "a", dependencies: [first.id],
                                          staysUnassigned: true), project)
        #expect(task.agentID == nil)
        #expect(ProjectTaskStore.recipient(for: task, roster: roster) == nil)
        task = try #require(finish(first, project).first { $0.id == task.id })
        #expect(task.agentID == nil && task.staysUnassigned == true)

        // Neither a lead nor a manager gives it away or lifts the hold.
        for id in ["lead", "pm"] {
            let caller = try #require(roster.agents.first { $0.id == id })
            var changed = task
            changed.agentID = "dev"
            changed.staysUnassigned = nil
            #expect(throws: ProjectTaskError.self) {
                try ProjectTaskStore.save(changed, project: project.path, roster: roster, caller: caller, creating: false)
            }
            changed.agentID = nil
            try ProjectTaskStore.save(changed, project: project.path, roster: roster, caller: caller, creating: false)
            #expect(try ProjectTaskStore.load(project: project.path).first { $0.id == task.id }?.staysUnassigned == true)
        }

        task.agentID = "dev"
        try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: nil, creating: false)
        let assigned = try ProjectTaskStore.load(project: project.path).first { $0.id == task.id }
        #expect(assigned?.agentID == "dev" && assigned?.staysUnassigned == nil)
    }

    @Test func takingTheAgentOffKeepsTheTaskForTheUser() throws {
        let project = try Project(assign: true)
        var task = try create(ProjectTask(title: "Fix the parser", roomID: "a", agentID: "dev"), project)
        var delivery = ProjectTaskDelivery()
        delivery.update([task], roster: roster)
        task.agentID = nil
        task.staysUnassigned = true
        try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: nil, creating: false)
        delivery.update(try ProjectTaskStore.load(project: project.path), roster: roster)
        for agent in roster.agents {
            #expect(delivery.takeNotice(for: agent)?.contains("Distribute") != true)
        }
    }

    // MARK: - Review

    @Test func doneTaskGetsAnIndependentReview() throws {
        let project = try Project(review: true)
        let task = try create(ProjectTask(title: "Fix the parser", roomID: "a", agentID: "dev"), project)
        let tasks = try finish(task, project, as: "dev")
        #expect(tasks.count == 2)
        let review = try #require(tasks.first { $0.id != task.id })
        #expect(review.title == "Review: Fix the parser")
        #expect(ProjectTaskCommand.reviewedTaskID(of: review) == task.id)
        #expect(review.roomID == "a")
        #expect(review.agentID == "qa")
        #expect(review.status == .todo)
    }

    @Test func reviewIncludesOriginalResultButStartsWithoutItsOwn() throws {
        let project = try Project(review: true)
        var task = ProjectTask(title: "Fix the parser", roomID: "a", agentID: "dev")
        task.result = "Fixed escaping."
        let saved = try create(task, project)
        let review = try #require(try finish(saved, project).first { $0.id != task.id })
        #expect(review.description.contains("Result:\nFixed escaping."))
        #expect(review.result == nil)
    }

    @Test func theAuthorNeverReviewsItself() throws {
        let project = try Project(review: true)
        let task = try create(ProjectTask(title: "Fix the parser", roomID: "a", agentID: "qa"), project)
        let review = try #require(try finish(task, project).first { $0.id != task.id })
        #expect(review.agentID == "dev")
    }

    @Test func noReviewerLeavesTheReviewUnassigned() throws {
        let project = try Project(review: true)
        let task = try create(ProjectTask(title: "Fix the parser", roomID: "b", agentID: "other"), project)
        let review = try #require(try finish(task, project).first { $0.id != task.id })
        #expect(review.roomID == "b")
        #expect(review.agentID == nil)
    }

    @Test func reviewsNeitherDuplicateNorChain() throws {
        let project = try Project(review: true)
        let task = try create(ProjectTask(title: "Fix the parser", roomID: "a", agentID: "dev"), project)
        var tasks = try finish(task, project)
        // Reopened and done again: still one review.
        var reopened = try #require(tasks.first { $0.id == task.id })
        reopened.status = .inProgress
        try ProjectTaskStore.save(reopened, project: project.path, roster: roster, caller: nil, creating: false)
        tasks = try finish(task, project)
        #expect(tasks.count == 2)
        // The review done: no review of the review.
        let review = try #require(tasks.first { $0.id != task.id })
        tasks = try finish(review, project)
        #expect(tasks.count == 2)
        // Saving a done task again without a status change adds nothing.
        try ProjectTaskStore.save(try #require(tasks.first { $0.id == task.id }), project: project.path,
                                  roster: roster, caller: nil, creating: false)
        #expect(try ProjectTaskStore.load(project: project.path).count == 2)
    }

    @Test func aReworkedTaskIsReviewedOncePerRound() throws {
        let project = try Project(review: true)
        let task = try create(ProjectTask(title: "Fix the parser", roomID: "a", agentID: "dev"), project)
        var tasks = try finish(task, project)
        for round in 1...2 {
            let done = try #require(tasks.first { $0.id == task.id })
            try ProjectTaskStore.save(try done.requestingChanges("Round \(round)"), project: project.path,
                                      roster: roster, caller: nil, creating: false)
            tasks = try finish(task, project)
            #expect(tasks.count == round + 2)
            #expect(tasks.last?.description.hasPrefix("Review of task \(task.id) (revision \(round)).") == true)
            #expect(tasks.last.flatMap(ProjectTaskCommand.reviewedTaskID) == task.id)
        }
        // Reopened by status alone, the same round: nothing new.
        var reopened = try #require(tasks.first { $0.id == task.id })
        reopened.status = .inProgress
        try ProjectTaskStore.save(reopened, project: project.path, roster: roster, caller: nil, creating: false)
        #expect(try finish(task, project).count == 4)
    }

    @Test func aLongReviewKeepsTheLatestRequestAndTheResult() throws {
        let limit = ProjectTaskStore.maxDescriptionLength
        var task = ProjectTask(title: "Fix", description: String(repeating: "d", count: limit), status: .done)
        task = try task.requestingChanges("Older request")
        task.status = .done
        task = try task.requestingChanges("Handle empty input")
        task.result = "Added the guard."
        let text = ProjectTaskStore.reviewText([ProjectTaskStore.reviewHeader(for: task)], for: task)
        #expect(text.count <= limit)
        #expect(text.contains("…\n\nRequested changes:\nHandle empty input\n\nResult:\nAdded the guard."))

        // Even when the latest request and the result alone exceed the limit, both survive.
        task.status = .done
        task = try task.requestingChanges("Newest " + String(repeating: "r", count: limit - 7))
        task.result = "Outcome " + String(repeating: "o", count: limit - 8)
        let cut = ProjectTaskStore.reviewText(["Intro"], for: task)
        #expect(cut.count <= limit)
        #expect(cut.contains("Requested changes:\nNewest ") && cut.contains("Result:\nOutcome "))
    }

    @Test func reviewIsOffByDefault() throws {
        let project = try Project()
        let task = try create(ProjectTask(title: "Fix the parser", roomID: "a", agentID: "dev"), project)
        #expect(try finish(task, project).count == 1)
    }

    @Test func designReviewGoesToAnotherDesignerOrQA() throws {
        let project = try Project(review: true)
        let task = try create(ProjectTask(title: "Design the onboarding mockup", roomID: "a", agentID: "art"), project)
        let review = try #require(try finish(task, project).first { $0.id != task.id })
        #expect(review.agentID == "qa")
    }

    @Test func reviewCarriesTheWorktreeAndTheRequirements() throws {
        let project = try Project(review: true)
        var roster = roster
        roster.agents[1] = RoomAgent(id: "dev", name: "dev", roleID: "backend", presetID: "claude", model: "sonnet",
                                     worktree: true, directory: "/p/.worktrees/dev", roomID: "a")
        let long = "Keep the API. " + String(repeating: "x", count: ProjectTaskStore.maxDescriptionLength)
        var task = ProjectTask(title: "Fix the parser", description: String(long.prefix(ProjectTaskStore.maxDescriptionLength)),
                               roomID: "a", agentID: "dev")
        task = try create(task, project, roster: roster)
        task.status = .done
        try ProjectTaskStore.save(task, project: project.path, roster: roster, caller: nil, creating: false)
        let review = try #require(try ProjectTaskStore.load(project: project.path).first { $0.id != task.id })
        #expect(review.description.hasPrefix("Review of task \(task.id). Fix the parser"))
        #expect(review.description.contains("Author’s worktree: /p/.worktrees/dev"))
        #expect(review.description.contains("Requirements:\nKeep the API."))
        #expect(review.description.hasSuffix("…"))
        #expect(review.description.count == ProjectTaskStore.maxDescriptionLength)
    }

    @Test func olderReviewDraftsDoNotGetReviews() throws {
        let project = try Project(review: true)
        let draft = try create(ProjectTask(title: "Review · Fix", description: "Review task 0a1b2c3d — Fix",
                                           roomID: "a", agentID: "qa"), project)
        #expect(ProjectTaskCommand.reviewedTaskID(of: draft) == "0a1b2c3d")
        #expect(try finish(draft, project).count == 1)
    }

    @Test func aPlainAgentsReviewStaysInItsRoom() throws {
        let project = try Project(review: true)
        // A task of no room, only the agent's: the review stays in the agent's room.
        let task = try create(ProjectTask(title: "Fix the parser", agentID: "other"), project)
        let review = try #require(try finish(task, project, as: "other").first { $0.id != task.id })
        #expect(review.roomID == "b")
        #expect(review.agentID == nil)
    }

    @Test func aLeadsRoomlessTaskIsReviewedInItsRoom() throws {
        let project = try Project(review: true)
        let task = try create(ProjectTask(title: "Fix the parser"), project)
        let review = try #require(try finish(task, project, as: "lead").first { $0.id != task.id })
        #expect(review.roomID == "a")
        #expect(review.agentID == "qa")
    }

    // MARK: - Roles

    @Test func skillsAreReadFromRoleIDsAndTitles() {
        func skill(_ role: String) -> ProjectTaskCommand.Skill {
            ProjectTaskCommand.skill(of: agent("x", role: role))
        }
        #expect(skill("backend") == .code)
        #expect(skill("программист") == .code)
        #expect(skill("дизайнер") == .design)
        #expect(skill("reviewer") == .review)
        #expect(skill("qa") == .review)
        #expect(skill("docs") == .docs)
        #expect(skill("маркетолог") == .other)
        #expect(skill(ProjectTaskStore.managerRoleID) == .manager)
    }
}
