import Foundation
import Testing
@testable import AshCore

// MARK: - Fixtures

/// An empty project folder, removed after the test.
private func tempProject() throws -> String {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("ashterm-room-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
}

// MARK: - Roles

@Suite struct RoleCatalogTests {
    @Test func rolesAreDistinctAndComplete() {
        let ids = RoleCatalog.builtin.map(\.id)
        #expect(Set(ids).count == ids.count)
        for role in RoleCatalog.builtin {
            #expect(!role.title.isEmpty)
            #expect(!role.summary.isEmpty)
            #expect(!role.icon.isEmpty)
            #expect(!role.instructions.isEmpty)
            #expect(role.suggestedModel == nil || ["sonnet", "opus", "haiku"].contains(role.suggestedModel))
        }
    }

    @Test func lookupFindsRoles() {
        #expect(RoleCatalog.role(id: "backend")?.title == "Бэкенд-разработчик")
        #expect(RoleCatalog.role(id: "нет-такой") == nil)
    }
}

// MARK: - Room store

@Suite struct RoomStoreTests {
    @Test func rosterRoundTrips() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        #expect(RoomStore.load(project: project) == nil)

        let agent = try RoomStore.addAgent(project: project, name: "backend", roleID: "backend",
                                           presetID: "claude", model: "sonnet", worktree: false, directory: project)
        let room = try #require(RoomStore.load(project: project))
        #expect(room.agents.count == 1)
        #expect(room.agents.first?.name == "backend")
        #expect(room.agents.first?.roleID == "backend")
        #expect(room.agents.first?.model == "sonnet")
        #expect(room.agents.first?.id == agent.id)

        try RoomStore.removeAgent(project: project, id: agent.id)
        #expect(RoomStore.load(project: project)?.agents.isEmpty == true)
    }

    @Test func roomFileIsReadableJSON() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        _ = try RoomStore.addAgent(project: project, name: "qa", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: project)
        let text = try String(contentsOf: RoomStore.roomURL(for: project), encoding: .utf8)
        #expect(text.contains("\"name\" : \"qa\""))
        #expect(text.contains("20"))  // an ISO-8601 date, not a raw number
    }

    @Test func namesStayUnique() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        for _ in 0..<3 {
            _ = try RoomStore.addAgent(project: project, name: "backend", roleID: "backend",
                                       presetID: "claude", model: nil, worktree: false, directory: project)
        }
        let room = try #require(RoomStore.load(project: project))
        #expect(room.agents.map(\.name) == ["backend", "backend-2", "backend-3"])
        #expect(RoomStore.uniqueName(project: project, base: "backend") == "backend-4")
        #expect(RoomStore.uniqueName(project: project, base: "frontend") == "frontend")
    }

    @Test func sessionAndTaskSurviveTheReload() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        _ = try RoomStore.addAgent(project: project, name: "backend", roleID: "backend", presetID: "claude",
                                   model: nil, worktree: false, directory: project,
                                   sessionID: "abc123def456", task: "Реализуй API /users")
        let agent = try #require(RoomStore.load(project: project)?.agents.first)
        #expect(agent.sessionID == "abc123def456")
        #expect(agent.task == "Реализуй API /users")
    }

    @Test func roomFilesWithoutTheNewFieldsStillDecode() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let json = """
        {"agents":[{"id":"x","name":"backend","roleID":"backend","presetID":"claude",
        "startedAt":"2026-12-14T10:00:00Z","worktree":false,"directory":"\(project)"}],
        "updatedAt":"2026-12-14T10:00:00Z"}
        """
        try FileManager.default.createDirectory(at: RoomStore.directory(for: project), withIntermediateDirectories: true)
        try json.write(to: RoomStore.roomURL(for: project), atomically: true, encoding: .utf8)
        let agent = try #require(RoomStore.load(project: project)?.agents.first)
        #expect(agent.name == "backend")
        #expect(agent.sessionID == nil)
        #expect(agent.task == nil)
    }

    @Test func sanitizeMakesFileSafeNames() {
        #expect(RoomStore.sanitize("Backend Dev!") == "backend-dev")
        #expect(RoomStore.sanitize("  ") == "agent")
        #expect(RoomStore.sanitize("---") == "agent")
        #expect(RoomStore.sanitize("a--b") == "a-b")
        #expect(RoomStore.sanitize("qa_2") == "qa_2")
    }

    @Test func messagesRoundTrip() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        try RoomStore.postMessage(project: project, from: "architect", to: "backend", text: "Сделай API /users")
        try RoomStore.postMessage(project: project, from: "qa", to: "backend", text: "Тесты упали")
        let inbox = try #require(RoomStore.readInbox(project: project, agent: "backend"))
        #expect(inbox.contains("от architect:"))
        #expect(inbox.contains("Сделай API /users"))
        #expect(inbox.contains("от qa:"))
        #expect(RoomStore.readInbox(project: project, agent: "нет-почты") == nil)
    }

    @Test func protocolTextNamesTheAgentAndItsPaths() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let text = RoomStore.protocolText(projectDirectory: project, agentName: "reviewer", roleTitle: "Код-ревьюер")
        #expect(text.contains("reviewer"))
        #expect(text.contains("Код-ревьюер"))
        #expect(text.contains(RoomStore.inboxURL(for: project, agent: "reviewer").path))
        #expect(text.contains(RoomStore.roomURL(for: project).path))
        #expect(text.contains("не мешали"))
    }

    @Test func gitignoreGetsTheRoomDirectory() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let gitignore = project + "/.gitignore"
        try "node_modules/\n".write(toFile: gitignore, atomically: true, encoding: .utf8)
        _ = try RoomStore.addAgent(project: project, name: "devops", roleID: "devops", presetID: "claude",
                                   model: nil, worktree: false, directory: project)
        _ = try RoomStore.addAgent(project: project, name: "docs", roleID: "docs", presetID: "claude",
                                   model: nil, worktree: false, directory: project)
        let text = try String(contentsOfFile: gitignore, encoding: .utf8)
        #expect(text.contains(".ashterm/"))
        #expect(text.components(separatedBy: ".ashterm/").count == 2)  // added once
        #expect(text.hasPrefix("node_modules/"))
    }
}

// MARK: - Scanner

@Suite struct RoomScannerTests {
    @Test func roomMakesAFolderAProject() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        _ = try RoomStore.addAgent(project: project, name: "architect", roleID: "architect",
                                   presetID: "claude", model: "opus", worktree: false, directory: project)
        let markers = ProjectScanner.markers(of: URL(fileURLWithPath: project), history: [:])
        #expect(markers.contains(.room))
        #expect(markers.isAgentProject)
    }
}

// MARK: - The whole flow the sheet runs

@Suite struct RoomFlowTests {
    /// What «Добавить и запустить» does to the disk: roster, mailbox, git, scanner.
    @Test func addingAgentsLeavesAWorkingRoom() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        try "node_modules/\n".write(toFile: project + "/.gitignore", atomically: true, encoding: .utf8)

        let architect = try RoomStore.addAgent(project: project, name: "architect", roleID: "architect",
                                               presetID: "claude", model: "opus", worktree: false, directory: project)
        let backend = try RoomStore.addAgent(project: project, name: "backend", roleID: "backend",
                                              presetID: "claude", model: "sonnet", worktree: false, directory: project)
        try RoomStore.postMessage(project: project, from: architect.name, to: backend.name,
                                  text: "Реализуй API /users, контракт во всех ролях общий.")

        // The roster survives a reload and the mailbox is where the protocol says.
        let room = try #require(RoomStore.load(project: project))
        #expect(room.agents.map(\.name) == ["architect", "backend"])
        let protocolText = RoomStore.protocolText(projectDirectory: project, agentName: backend.name,
                                                  roleTitle: "Бэкенд-разработчик")
        #expect(FileManager.default.fileExists(atPath: RoomStore.inboxURL(for: project, agent: "backend").path))
        #expect(protocolText.contains(RoomStore.inboxURL(for: project, agent: "backend").path))
        let inbox = try #require(RoomStore.readInbox(project: project, agent: "backend"))
        #expect(inbox.contains("от architect:"))

        // The folder now scans as a project with a room.
        let markers = ProjectScanner.markers(of: URL(fileURLWithPath: project), history: [:])
        #expect(markers.contains(.room))
        #expect(markers.isAgentProject)

        // Removing an agent keeps the room and the others' mail.
        try RoomStore.removeAgent(project: project, id: backend.id)
        let after = try #require(RoomStore.load(project: project))
        #expect(after.agents.map(\.name) == ["architect"])
        #expect(RoomStore.readInbox(project: project, agent: "backend") != nil)
    }
}
// MARK: - Role store

@Suite struct RoleStoreTests {
    private func store() throws -> RoleStore {
        RoleStore(url: URL(fileURLWithPath: try tempProject()).appendingPathComponent("roles.json"))
    }

    @Test func keepsOwnRolesAndEditsOfBuiltinOnes() throws {
        let store = try store()
        #expect(store.all() == RoleCatalog.builtin)

        var backend = try #require(RoleCatalog.role(id: "backend"))
        backend.summary = "Только API"
        try store.save(backend)
        let own = AgentRole(id: store.freeID(for: "Дизайнер"), title: "Дизайнер", icon: "paintbrush",
                            summary: "Макеты", instructions: "Делай макеты.")
        try store.save(own)

        #expect(store.all().count == RoleCatalog.builtin.count + 1)
        #expect(store.all().first { $0.id == "backend" }?.summary == "Только API")
        #expect(store.all().last == own)

        try store.remove(id: "backend")
        try store.remove(id: own.id)
        #expect(store.all() == RoleCatalog.builtin)
    }

    @Test func newRolesGetFreeIDs() throws {
        let store = try store()
        #expect(store.freeID(for: "Backend") == "backend-2")
        #expect(store.freeID(for: "  ") == "role")
    }

    @Test func brokenFileIsKeptAside() throws {
        let store = try store()
        try "not json".write(to: store.url, atomically: true, encoding: .utf8)
        #expect(store.all() == RoleCatalog.builtin)
        try store.save(AgentRole(id: "x", title: "X", icon: "star", summary: "x", instructions: "x"))
        let backup = store.url.appendingPathExtension("broken")
        #expect(try String(contentsOf: backup, encoding: .utf8) == "not json")
    }
}

// MARK: - Several rooms

@Suite struct RoomsTests {
    @Test func oldRostersGetTheMainRoom() throws {
        let json = #"{"agents":[{"id":"x","name":"a","roleID":"qa","presetID":"claude","startedAt":0,"worktree":false,"directory":"/p"}],"updatedAt":0}"#
        let roster = try JSONDecoder().decode(Roster.self, from: Data(json.utf8))
        #expect(roster.rooms == [.main])
        #expect(roster.agents(in: Room.mainID).count == 1)
    }

    @Test func removingARoomRemovesItsAgentsButNeverTheLastRoom() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        _ = try RoomStore.addAgent(project: project, name: "a", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: project)
        let room = try RoomStore.addRoom(project: project, name: "Front")
        _ = try RoomStore.addAgent(project: project, name: "b", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: project, roomID: room.id)
        try RoomStore.renameRoom(project: project, id: room.id, name: "Web")
        #expect(RoomStore.load(project: project)?.rooms.map(\.name) == ["Основная", "Web"])

        try RoomStore.removeRoom(project: project, id: room.id)
        try RoomStore.removeRoom(project: project, id: Room.mainID)
        let roster = try #require(RoomStore.load(project: project))
        #expect(roster.rooms.map(\.id) == [Room.mainID])
        #expect(roster.agents.map(\.name) == ["a"])
    }
}
