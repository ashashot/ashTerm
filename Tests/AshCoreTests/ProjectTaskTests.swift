import Foundation
import Testing
@testable import AshCore

// MARK: - Fixtures

private func tempProject() throws -> String {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("ashterm-task-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
}

func taskAgent(_ id: String, room: String, role: String = "backend") -> RoomAgent {
    RoomAgent(id: id, name: id, roleID: role, presetID: "claude", directory: "/tmp", roomID: room)
}

/// Two rooms, each with a lead and a worker, and a project manager in the first.
struct ProjectTaskTeam {
    let roomA = Room(id: "room-a", name: "A")
    let roomB = Room(id: "room-b", name: "B")
    let leadA = taskAgent("lead-a", room: "room-a")
    let workerA = taskAgent("worker-a", room: "room-a")
    let leadB = taskAgent("lead-b", room: "room-b")
    let workerB = taskAgent("worker-b", room: "room-b")
    let manager = taskAgent("manager", room: "room-a", role: ProjectTaskStore.managerRoleID)

    var roster: Roster {
        var roster = Roster(rooms: [roomA, roomB], agents: [leadA, workerA, leadB, workerB, manager])
        roster.appoint(leadA)
        roster.appoint(leadB)
        return roster
    }

    var rosterWithoutManager: Roster {
        var roster = roster
        roster.agents.removeAll { $0.id == manager.id }
        return roster
    }
}

// MARK: - Model

@Suite struct ProjectTaskModelTests {
    @Test func editingKeepsTheAttachments() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = ProjectTaskTeam().roster
        var task = ProjectTask(title: "t")
        task.attachments = ["/p/design.png"]
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
        task.title = "t2"
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: false)
        #expect(try ProjectTaskStore.load(project: project).first?.attachments == ["/p/design.png"])
    }

    @Test func idsAreShortSafeAndUnique() {
        let ids = (0..<500).map { _ in ProjectTask(title: "t").id }
        #expect(Set(ids).count == ids.count)
        for id in ids {
            #expect(id.count == 8)
            #expect(id.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        }
    }

    @Test func statusesHaveLabels() {
        #expect(ProjectTask.Status.allCases == [.todo, .inProgress, .blocked, .done])
        for status in ProjectTask.Status.allCases { #expect(!status.label.isEmpty) }
        #expect(ProjectTask(title: "t").status == .todo)
    }

    @Test func attemptsCountTheFirstTryAndEveryRework() throws {
        // A task without revisions has taken its first attempt, never zero.
        var task = ProjectTask(title: "t", status: .done)
        #expect(task.attempts == 1)
        task = try task.requestingChanges("Round 1")
        #expect(task.attempts == 2)
        task.status = .done
        task = try task.requestingChanges("Round 2")
        #expect(task.attempts == 3)
    }

    @Test func normalizedDropsBindingsThatAreGone() {
        let team = ProjectTaskTeam()
        var roster = team.roster
        let kept = ProjectTask(title: "t", roomID: "room-a", agentID: "worker-a")
        #expect(kept.normalized(in: roster) == kept)

        roster.agents.removeAll { $0.id == "worker-a" }
        let orphan = kept.normalized(in: roster)
        #expect(orphan.roomID == "room-a")
        #expect(orphan.agentID == nil)

        roster.rooms.removeAll { $0.id == "room-a" }
        #expect(kept.normalized(in: roster).roomID == nil)

        // An agent that moved to another room loses the task of its former room.
        let moved = ProjectTask(title: "t", roomID: "room-a", agentID: "worker-b")
        #expect(moved.normalized(in: team.roster).agentID == nil)
    }

    @Test func orchestrationFieldsSurviveNormalization() {
        let team = ProjectTaskTeam()
        let task = ProjectTask(title: "t", roomID: "room-a", roleID: "backend", dependencies: ["aaaa1111"])
        let normalized = task.normalized(in: team.roster)
        #expect(normalized.roleID == "backend")
        #expect(normalized.dependencies == ["aaaa1111"])
        // A task without them stays without them.
        #expect(ProjectTask(title: "t").roleID == nil)
        #expect(ProjectTask(title: "t").dependencies == nil)
    }
}

// MARK: - Storage

@Suite struct ProjectTaskStoreTests {
    @Test func savesAndLoads() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = ProjectTaskTeam().roster
        #expect(try ProjectTaskStore.load(project: project).isEmpty)

        let task = ProjectTask(title: "  Ship it  ", description: "notes", roomID: "room-a", agentID: "worker-a")
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)

        let loaded = try ProjectTaskStore.load(project: project)
        #expect(loaded.count == 1)
        #expect(loaded[0].id == task.id)
        #expect(loaded[0].title == "Ship it")
        #expect(loaded[0].agentID == "worker-a")

        var changed = loaded[0]
        changed.status = .inProgress
        try ProjectTaskStore.save(changed, project: project, roster: roster, caller: nil, creating: false)
        #expect(try ProjectTaskStore.load(project: project).first?.status == .inProgress)
        #expect(FileManager.default.fileExists(atPath: ProjectTaskStore.url(for: project).path))
    }

    @Test func attemptsSurviveTheStoreRoundTrip() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = ProjectTaskTeam().roster
        var task = ProjectTask(title: "t", roomID: "room-a", agentID: "worker-a", status: .done)
        task = try task.requestingChanges("Round 1")
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
        // The store rebuilds the task, so the revisions the attempts count reads must survive.
        let loaded = try #require(ProjectTaskStore.load(project: project).first)
        #expect(loaded.attempts == 2)
    }

    @Test func orchestrationFieldsRoundTripAndClean() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = ProjectTaskTeam().roster
        var task = ProjectTask(title: "Build the orchestrator", roomID: "room-a", roleID: " backend ")
        task.dependencies = ["aaaa1111", "aaaa1111", " bbbb2222 "]
        let selfId = task.id
        task.dependencies?.append(selfId) // a self-dependency is dropped
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)

        let saved = try #require(ProjectTaskStore.load(project: project).first { $0.id == task.id })
        #expect(saved.roleID == "backend")
        #expect(saved.dependencies == ["aaaa1111", "bbbb2222"])

        // Editing keeps both fields, since the store rebuilds the task through `keeping`.
        var edited = saved
        edited.status = .inProgress
        try ProjectTaskStore.save(edited, project: project, roster: roster, caller: nil, creating: false)
        let reloaded = try #require(ProjectTaskStore.load(project: project).first { $0.id == task.id })
        #expect(reloaded.roleID == "backend")
        #expect(reloaded.dependencies == ["aaaa1111", "bbbb2222"])
    }

    @Test func tasksWithoutOrchestrationFieldsStillDecode() throws {
        let json = """
            [{"id":"aaaa1111","title":"old","description":"","status":"todo",\
            "createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}]
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let tasks = try decoder.decode([ProjectTask].self, from: Data(json.utf8))
        #expect(tasks.count == 1)
        #expect(tasks[0].roleID == nil)
        #expect(tasks[0].dependencies == nil)
    }

    @Test func refusesDuplicatesAndMissingTasks() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = ProjectTaskTeam().roster
        let task = ProjectTask(title: "t")
        #expect(throws: ProjectTaskError.notFound(task.id)) {
            try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: false)
        }
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
        #expect(throws: ProjectTaskError.alreadyExists(task.id)) {
            try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
        }
    }

    @Test func damagedFileThrowsInsteadOfReadingEmpty() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        try FileManager.default.createDirectory(at: RoomStore.directory(for: project), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: ProjectTaskStore.url(for: project))
        #expect(throws: (any Error).self) { try ProjectTaskStore.load(project: project) }
        #expect(throws: (any Error).self) {
            try ProjectTaskStore.save(ProjectTask(title: "t"), project: project, roster: ProjectTaskTeam().roster,
                                      caller: nil, creating: true)
        }
        #expect(try String(contentsOf: ProjectTaskStore.url(for: project), encoding: .utf8) == "not json")
    }

    @Test func creationDateCannotBeRewritten() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = ProjectTaskTeam().roster
        let task = ProjectTask(title: "t")
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)
        let stored = try #require(try ProjectTaskStore.load(project: project).first)
        // Same id as the stored task, a different creation date: the stored one stays.
        var object = try #require(try JSONSerialization.jsonObject(
            with: JSONEncoder.iso().encode(ProjectTask(title: "other"))) as? [String: Any])
        object["id"] = task.id
        object["createdAt"] = "2000-01-01T00:00:00Z"
        let forged = try JSONDecoder.iso().decode(ProjectTask.self, from: JSONSerialization.data(withJSONObject: object))
        try ProjectTaskStore.save(forged, project: project, roster: roster, caller: nil, creating: false)
        let after = try #require(try ProjectTaskStore.load(project: project).first)
        #expect(after.title == "other")
        #expect(after.createdAt == stored.createdAt)
    }

    @Test func concurrentSavesKeepEveryTask() async throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = ProjectTaskTeam().roster
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask {
                    try? ProjectTaskStore.save(ProjectTask(title: "task \(index)"), project: project,
                                               roster: roster, caller: nil, creating: true)
                }
            }
        }
        #expect(try ProjectTaskStore.load(project: project).count == 20)
    }
}

// MARK: - Validation

@Suite struct ProjectTaskValidationTests {
    private func save(_ task: ProjectTask) throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        try ProjectTaskStore.save(task, project: project, roster: ProjectTaskTeam().roster, caller: nil, creating: true)
    }

    @Test func rejectsBadContent() {
        #expect(throws: ProjectTaskError.emptyTitle) { try save(ProjectTask(title: " \n ")) }
        #expect(throws: ProjectTaskError.titleTooLong) {
            try save(ProjectTask(title: String(repeating: "x", count: ProjectTaskStore.maxTitleLength + 1)))
        }
        #expect(throws: ProjectTaskError.descriptionTooLong) {
            try save(ProjectTask(title: "t", description: String(repeating: "x", count: ProjectTaskStore.maxDescriptionLength + 1)))
        }
    }

    @Test func rejectsBadBindings() {
        #expect(throws: ProjectTaskError.unknownRoom("nowhere")) { try save(ProjectTask(title: "t", roomID: "nowhere")) }
        #expect(throws: ProjectTaskError.unknownAgent("nobody")) { try save(ProjectTask(title: "t", agentID: "nobody")) }
        #expect(throws: ProjectTaskError.agentNotInRoom(agentID: "worker-b", roomID: "room-a")) {
            try save(ProjectTask(title: "t", roomID: "room-a", agentID: "worker-b"))
        }
    }

    @Test func rejectsUnsafeIDs() throws {
        let task = ProjectTask(title: "t")
        let json = String(decoding: try JSONEncoder.iso().encode(task), as: UTF8.self)
            .replacingOccurrences(of: task.id, with: "../evil")
        let bad = try JSONDecoder.iso().decode(ProjectTask.self, from: Data(json.utf8))
        #expect(throws: ProjectTaskError.invalidID) { try save(bad) }
    }
}

// MARK: - Rights

@Suite struct ProjectTaskRightsTests {
    let team = ProjectTaskTeam()

    @Test func whoSeesWhat() {
        let roster = team.roster
        let inA = ProjectTask(title: "t", roomID: "room-a")
        let ofWorkerA = ProjectTask(title: "t", agentID: "worker-a")
        let loose = ProjectTask(title: "t")

        for task in [inA, ofWorkerA, loose] {
            #expect(ProjectTaskStore.canAccess(task, roster: roster, caller: team.manager))
        }
        #expect(ProjectTaskStore.canAccess(inA, roster: roster, caller: team.leadA))
        #expect(ProjectTaskStore.canAccess(ofWorkerA, roster: roster, caller: team.leadA))
        #expect(!ProjectTaskStore.canAccess(inA, roster: roster, caller: team.leadB))
        #expect(!ProjectTaskStore.canAccess(ofWorkerA, roster: roster, caller: team.leadB))
        #expect(ProjectTaskStore.canAccess(loose, roster: roster, caller: team.leadA))
        #expect(ProjectTaskStore.canAccess(loose, roster: roster, caller: team.leadB))

        #expect(ProjectTaskStore.canAccess(ofWorkerA, roster: roster, caller: team.workerA))
        #expect(!ProjectTaskStore.canAccess(inA, roster: roster, caller: team.workerA))
        #expect(!ProjectTaskStore.canAccess(loose, roster: roster, caller: team.workerA))
        #expect(!ProjectTaskStore.canAccess(ofWorkerA, roster: roster, caller: team.workerB))

        let stranger = taskAgent("stranger", room: "room-a", role: ProjectTaskStore.managerRoleID)
        #expect(!ProjectTaskStore.canAccess(loose, roster: roster, caller: stranger))
    }

    @Test func onlyManagersAndLeadsCreate() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = team.roster
        func create(_ task: ProjectTask, by caller: RoomAgent) throws {
            try ProjectTaskStore.save(task, project: project, roster: roster, caller: caller, creating: true)
        }
        try create(ProjectTask(title: "t", roomID: "room-b"), by: team.manager)
        try create(ProjectTask(title: "t", roomID: "room-a", agentID: "worker-a"), by: team.leadA)
        try create(ProjectTask(title: "t"), by: team.leadB)
        #expect(throws: ProjectTaskError.forbidden) { try create(ProjectTask(title: "t", roomID: "room-a"), by: team.leadB) }
        #expect(throws: ProjectTaskError.forbidden) { try create(ProjectTask(title: "t", agentID: "worker-a"), by: team.workerA) }
        #expect(try ProjectTaskStore.load(project: project).count == 3)
    }

    @Test func workersChangeOnlyTheirTasksAndNotTheBindings() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = team.roster
        let task = ProjectTask(title: "t", roomID: "room-a", agentID: "worker-a")
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)

        var progress = task
        progress.status = .inProgress
        try ProjectTaskStore.save(progress, project: project, roster: roster, caller: team.workerA, creating: false)
        #expect(throws: ProjectTaskError.forbidden) {
            try ProjectTaskStore.save(progress, project: project, roster: roster, caller: team.workerB, creating: false)
        }

        var handOff = progress
        handOff.agentID = nil
        #expect(throws: ProjectTaskError.forbidden) {
            try ProjectTaskStore.save(handOff, project: project, roster: roster, caller: team.workerA, creating: false)
        }
        try ProjectTaskStore.save(handOff, project: project, roster: roster, caller: team.leadA, creating: false)
        #expect(try ProjectTaskStore.load(project: project).first?.agentID == nil)
    }

    @Test func agentUpdatesATaskWhoseRoomIsGone() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let task = ProjectTask(title: "t", roomID: "room-b", agentID: "worker-b")
        try ProjectTaskStore.save(task, project: project, roster: team.roster, caller: nil, creating: true)

        // Room B is removed and its worker moved to room A.
        var roster = team.roster
        roster.rooms.removeAll { $0.id == "room-b" }
        let index = roster.agents.firstIndex { $0.id == "worker-b" }!
        roster.agents[index].roomID = "room-a"
        let worker = roster.agents[index]

        var done = task
        done.status = .done
        try ProjectTaskStore.save(done, project: project, roster: roster, caller: worker, creating: false)
        let stored = try #require(try ProjectTaskStore.load(project: project).first)
        #expect(stored.status == .done)
        #expect(stored.roomID == nil)
        #expect(stored.agentID == "worker-b")
    }

    @Test func leadsCannotMoveTasksOutOfTheirReach() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let roster = team.roster
        let task = ProjectTask(title: "t", roomID: "room-a")
        try ProjectTaskStore.save(task, project: project, roster: roster, caller: nil, creating: true)

        var moved = task
        moved.roomID = "room-b"
        #expect(throws: ProjectTaskError.forbidden) {
            try ProjectTaskStore.save(moved, project: project, roster: roster, caller: team.leadA, creating: false)
        }
        #expect(throws: ProjectTaskError.forbidden) {
            try ProjectTaskStore.save(moved, project: project, roster: roster, caller: team.leadB, creating: false)
        }
        try ProjectTaskStore.save(moved, project: project, roster: roster, caller: team.manager, creating: false)
        #expect(try ProjectTaskStore.load(project: project).first?.roomID == "room-b")
    }

    @Test func callerUnknownToTheRosterIsRefused() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let forged = taskAgent("ghost", room: "room-a", role: ProjectTaskStore.managerRoleID)
        #expect(throws: ProjectTaskError.forbidden) {
            try ProjectTaskStore.save(ProjectTask(title: "t"), project: project, roster: team.roster,
                                      caller: forged, creating: true)
        }
    }
}

// MARK: - Routing

@Suite struct ProjectTaskRoutingTests {
    let team = ProjectTaskTeam()

    @Test func assignedAgentGetsIt() {
        let task = ProjectTask(title: "t", roomID: "room-b", agentID: "worker-b")
        #expect(ProjectTaskStore.recipient(for: task, roster: team.roster)?.id == "worker-b")
    }

    @Test func unassignedGoesToTheManager() {
        #expect(ProjectTaskStore.recipient(for: ProjectTask(title: "t", roomID: "room-b"), roster: team.roster)?.id == "manager")
    }

    @Test func withoutAManagerToTheLead() {
        let roster = team.rosterWithoutManager
        #expect(ProjectTaskStore.recipient(for: ProjectTask(title: "t", roomID: "room-b"), roster: roster)?.id == "lead-b")
        #expect(ProjectTaskStore.recipient(for: ProjectTask(title: "t"), roster: roster)?.id == "lead-a")
    }

    @Test func removedAgentFallsBackToTheRoute() {
        var roster = team.rosterWithoutManager
        roster.agents.removeAll { $0.id == "worker-b" }
        let task = ProjectTask(title: "t", roomID: "room-b", agentID: "worker-b")
        #expect(ProjectTaskStore.recipient(for: task, roster: roster)?.id == "lead-b")
    }

    @Test func taskWithoutARoomPrefersALeadThatWorks() {
        var roster = ProjectTaskTeam().rosterWithoutManager
        let index = roster.rooms.firstIndex { $0.id == "room-a" }!
        roster.rooms[index].isPaused = true
        #expect(ProjectTaskStore.recipient(for: ProjectTask(title: "t"), roster: roster)?.id == "lead-b")
    }

    @Test func finishedTasksGoNowhere() {
        let task = ProjectTask(title: "t", agentID: "worker-a", status: .done)
        #expect(ProjectTaskStore.recipient(for: task, roster: team.roster) == nil)
    }
}

// MARK: - Helpers

private extension JSONEncoder {
    static func iso() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static func iso() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
