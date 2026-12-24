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
        #expect(RoleCatalog.role(id: "backend")?.title == "Backend Developer")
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

    @Test func relaunchedAgentKeepsItsPlace() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try RoomStore.addAgent(project: project, name: "backend", roleID: "backend",
                                           presetID: "claude", model: nil, worktree: false, directory: project,
                                           sessionID: "old")
        var changed = false
        try RoomStore.update(project: project) { changed = $0.remember(conversation: "c1", of: agent.id) }
        #expect(changed)
        try RoomStore.update(project: project) { changed = $0.remember(conversation: "c1", of: agent.id) }
        #expect(!changed)

        try RoomStore.update(project: project) { $0.attach(agent.id, to: "resumed", keepingConversation: true) }
        var roster = try #require(RoomStore.load(project: project))
        #expect(roster.agents.count == 1)
        #expect(roster.agents[0].name == "backend")
        #expect(roster.agents[0].sessionID == "resumed")
        #expect(roster.agents[0].conversationID == "c1")

        try RoomStore.update(project: project) { $0.attach(agent.id, to: "fresh", keepingConversation: false) }
        roster = try #require(RoomStore.load(project: project))
        #expect(roster.agents[0].sessionID == "fresh")
        #expect(roster.agents[0].conversationID == nil)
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

    @Test func firstAgentKeepsItsMainRoomRoleSessionAndTaskAfterReload() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        _ = try RoomStore.addAgent(project: project, name: "backend", roleID: "backend", presetID: "claude",
                                   model: nil, worktree: false, directory: project,
                                   sessionID: "abc123def456", task: "Implement the users API", roomID: Room.mainID)
        let roster = try #require(RoomStore.load(project: project))
        #expect(roster.rooms.map(\.id) == [Room.mainID])
        let agent = try #require(roster.agents(in: Room.mainID).first)
        #expect(agent.roomID == Room.mainID)
        #expect(agent.roleID == "backend")
        #expect(agent.presetID == "claude")
        #expect(agent.sessionID == "abc123def456")
        #expect(agent.task == "Implement the users API")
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
        #expect(inbox.contains("from architect:"))
        #expect(inbox.contains("Сделай API /users"))
        #expect(inbox.contains("from qa:"))
        #expect(RoomStore.readInbox(project: project, agent: "нет-почты") == nil)
    }

    @Test func protocolTextNamesTheAgentAndItsPaths() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let text = RoomStore.protocolText(projectDirectory: project, agentName: "reviewer", roleTitle: "Код-ревьюер", roomName: "Основная")
        #expect(text.contains("reviewer"))
        #expect(text.contains("Код-ревьюер"))
        #expect(text.contains("ashterm inbox"))
        #expect(text.contains("ashterm memory add decision|requirement|problem|result"))
        #expect(text.contains("Основная"))
        #expect(text.contains("out of each other"))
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
                                                  roleTitle: "Бэкенд-разработчик", roomName: "Основная")
        #expect(FileManager.default.fileExists(atPath: RoomStore.inboxURL(for: project, agent: "backend").path))
        #expect(protocolText.contains("ashterm msg"))
        let inbox = try #require(RoomStore.readInbox(project: project, agent: "backend"))
        #expect(inbox.contains("from architect:"))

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
        #expect(RoomStore.load(project: project)?.rooms.map(\.name) == ["Main", "Web"])

        try RoomStore.removeRoom(project: project, id: room.id)
        try RoomStore.removeRoom(project: project, id: Room.mainID)
        let roster = try #require(RoomStore.load(project: project))
        #expect(roster.rooms.map(\.id) == [Room.mainID])
        #expect(roster.agents.map(\.name) == ["a"])
    }
}

// MARK: - Leads and mail

@Suite struct LeadershipTests {
    private func agent(_ name: String, room: String) -> RoomAgent {
        RoomAgent(id: name, name: name, roleID: "qa", presetID: "claude", directory: "/p", roomID: room)
    }

    private var roster: Roster {
        Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")],
               agents: [agent("a1", room: "a"), agent("a2", room: "a"), agent("a3", room: "a"), agent("b1", room: "b")])
    }

    @Test func onlyLeadsTalkAcrossRooms() {
        var roster = roster
        let agents = roster.agents
        #expect(roster.canSend(from: agents[0], to: agents[1]))
        #expect(!roster.canSend(from: agents[0], to: agents[3]))
        #expect(roster.isLead(agents[3]))  // alone in its room
        #expect(!roster.canSend(from: agents[3], to: agents[0]))
        roster.appoint(agents[0])
        #expect(roster.canSend(from: agents[0], to: agents[3]))
        #expect(roster.canSend(from: agents[3], to: agents[0]))
        #expect(!roster.canSend(from: agents[3], to: agents[1]))
        #expect(!roster.canSend(from: agents[1], to: agents[3]))
        #expect(!roster.canSend(from: agents[0], to: agents[0]))
    }

    @Test func electionWaitsForEveryVoterAndATieGoesToTheFirst() {
        var roster = roster
        #expect(roster.needsElection(in: "a"))
        #expect(!roster.needsElection(in: "b"))
        roster.startElection(in: "a")
        #expect(!roster.needsElection(in: "a"))
        let voters: Set = ["a1", "a2"]
        roster.vote(by: "a1", for: "a2")
        #expect(roster.settleElection(in: "a", voters: voters) == nil)
        roster.vote(by: "a2", for: "a1")
        #expect(roster.settleElection(in: "a", voters: voters)?.id == "a1")
        #expect(roster.lead(of: "a")?.id == "a1")
        #expect(roster.rooms[0].isElecting == nil)
    }

    @Test func aDepartedLeadCallsForANewElection() {
        var roster = roster
        roster.appoint(roster.agents[0])
        roster.agents.removeFirst()
        #expect(roster.lead(of: "a") == nil)
        #expect(roster.needsElection(in: "a"))
    }

    @Test func mailIsReadOnce() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let agent = try RoomStore.addAgent(project: project, name: "qa", roleID: "qa", presetID: "claude",
                                           model: nil, worktree: false, directory: project)
        func current() throws -> RoomAgent { try #require(RoomStore.load(project: project)?.agents.first) }
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "первое")
        #expect(try RoomStore.unread(project: project, agent: current()).contains("первое"))
        #expect(try RoomStore.unread(project: project, agent: current()).isEmpty)
        try RoomStore.postMessage(project: project, from: "a", to: agent.name, text: "второе")
        let fresh = try RoomStore.unread(project: project, agent: current())
        #expect(fresh.contains("второе"))
        #expect(!fresh.contains("первое"))
        #expect(try RoomStore.unread(project: project, agent: current(), all: true).contains("первое"))
    }
}

@Suite struct PauseTests {
    private func agent(_ name: String, room: String) -> RoomAgent {
        RoomAgent(id: name, name: name, roleID: "qa", presetID: "claude", directory: "/p", roomID: room)
    }

    @Test func aPausedLeadIsReplacedButAPausedRoomKeepsIts() {
        var roster = Roster(rooms: [Room(id: "a", name: "A"), Room(id: "b", name: "B")],
                            agents: [agent("a1", room: "a"), agent("a2", room: "a"), agent("a3", room: "a"), agent("b1", room: "b")])
        roster.appoint(roster.agents[0])

        roster.rooms[0].isPaused = true
        #expect(roster.isPaused(roster.agents[1]))
        #expect(roster.lead(of: "a")?.id == "a1")
        #expect(!roster.needsElection(in: "a"))

        roster.rooms[0].isPaused = false
        roster.agents[0].isPaused = true
        #expect(roster.lead(of: "a") == nil)
        #expect(roster.needsElection(in: "a"))

        roster.agents[1].isPaused = true
        #expect(roster.lead(of: "a")?.id == "a3")
    }
}

@Suite struct RoleGenerationTests {
    @Test func readsADraftOutOfTheAnswer() throws {
        let answer = """
        Вот роль:
        ```json
        {"summary": "Макеты", "instructions": "Ты — дизайнер.\\nДелай:\\n- макеты", "icon": "paintbrush", "model": "gpt"}
        ```
        """
        let draft = try #require(RoleGeneration.parse(answer, icons: ["paintbrush"]))
        #expect(draft.summary == "Макеты")
        #expect(draft.instructions == "Ты — дизайнер.\nДелай:\n- макеты")
        #expect(draft.icon == "paintbrush")
        #expect(draft.model == nil)
    }

    @Test func refusesAnAnswerWithoutInstructions() {
        #expect(RoleGeneration.parse("Не могу", icons: []) == nil)
        #expect(RoleGeneration.parse(#"{"summary":"x","instructions":" "}"#, icons: []) == nil)
    }

    @Test func promptCarriesTheTitleAndTheHint() {
        let text = RoleGeneration.prompt(title: "Дизайнер", hint: "только мобильные", icons: ["person"])
        #expect(text.contains("\"Дизайнер\""))
        #expect(text.contains("только мобильные"))
        #expect(!RoleGeneration.prompt(title: "Дизайнер", hint: "", icons: []).contains("пожелание"))
    }
}

// MARK: - Chat

@Suite struct ChatTests {
    @Test func keepsTheConversationAndTellsWhatWasRead() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let developer = try RoomStore.addAgent(project: project, name: "developer", roleID: "backend",
                                               presetID: "claude", model: nil, worktree: false, directory: project)

        let question = try RoomStore.send(project: project, from: nil, to: [developer], text: "Status?\nShort one.")
        try RoomStore.send(project: project, from: developer, fromTitle: "Developer", to: [], text: "Done")

        let chat = RoomStore.chat(project: project)
        #expect(chat.map(\.text) == ["Status?\nShort one.", "Done"])
        #expect(chat.first?.isFromUser == true)
        #expect(chat.last?.to.first?.name == ChatMessage.userName)
        #expect(chat.last?.roomIDs == [Room.mainID])
        #expect(RoomStore.readInbox(project: project, agent: "developer")?.contains("Status?") == true)

        // The letter counts as read once the agent has read its mailbox to the end of it.
        let end = try #require(question.to.first?.mailboxEnd)
        #expect((RoomStore.load(project: project)?.agents.first?.inboxRead ?? 0) < end)
        _ = try RoomStore.unread(project: project, agent: developer)
        #expect((RoomStore.load(project: project)?.agents.first?.inboxRead ?? 0) >= end)
    }

    @Test func chatTailSpansBlocksAndToleratesMissingFinalNewline() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let long = String(repeating: "🌍Привет", count: 10_000)
        for text in ["older", long, "latest"] {
            try RoomStore.send(project: project, from: nil, to: [], text: text)
        }
        let url = RoomStore.chatURL(for: project)
        var data = try Data(contentsOf: url)
        data.removeLast()
        let separator = try #require(data.lastIndex(of: 0x0A))
        data.insert(0x0A, at: separator)
        try data.write(to: url)
        #expect(RoomStore.chat(project: project, limit: 2).map(\.text) == [long, "latest"])
        #expect(RoomStore.chat(project: project, limit: 1).map(\.text) == ["latest"])
        #expect(RoomStore.chat(project: project, limit: 0).isEmpty)
        #expect(RoomStore.chat(project: project, limit: -1).isEmpty)
    }

    @Test func damagedLineIsSkipped() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        try RoomStore.send(project: project, from: nil, to: [], text: "one")
        let url = RoomStore.chatURL(for: project)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{broken\n".utf8))
        try handle.close()
        try RoomStore.send(project: project, from: nil, to: [], text: "two")
        #expect(RoomStore.chat(project: project).map(\.text) == ["one", "two"])
    }

    @Test func nobodyCanBeNamedUser() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        #expect(RoomStore.uniqueName(project: project, base: "User") == "user-2")
    }
}

// MARK: - Cross-project rooms

@Suite struct RoomDirectoryTests {
    /// A root folder holding project folders, removed after the test.
    private func tempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ashterm-directory-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func project(_ root: URL, _ name: String) throws -> String {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    @Test func scanFindsTheRoomsOfEveryProject() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let alpha = try project(root, "alpha")
        let beta = try project(root, "beta")
        let architect = try RoomStore.addAgent(project: alpha, name: "architect", roleID: "architect",
                                               presetID: "claude", model: nil, worktree: false, directory: alpha)
        _ = try RoomStore.addAgent(project: alpha, name: "backend", roleID: "backend", presetID: "claude",
                                   model: nil, worktree: false, directory: alpha)
        _ = try RoomStore.addAgent(project: beta, name: "qa", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: beta)
        try RoomStore.update(project: alpha) { $0.appoint(architect) }

        let entries = RoomDirectory.scan(root: root)
        #expect(entries.map(\.projectName) == ["alpha", "beta"])
        #expect(entries.first?.roomName == "Main")
        #expect(entries.first?.lead?.name == "architect")
        #expect(entries.first?.lead?.roleID == "architect")
        #expect(entries.first?.agentCount == 2)
        #expect(entries.last?.lead?.name == "qa")
        #expect(entries.last?.agentCount == 1)
        // A folder without a room is not a room of anyone.
        _ = try project(root, "plain")
        #expect(RoomDirectory.scan(root: root).count == 2)
    }

    @Test func aProjectWithSeveralRoomsGetsOneEntryEach() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let alpha = try project(root, "alpha")
        _ = try RoomStore.addAgent(project: alpha, name: "a", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: alpha)
        let web = try RoomStore.addRoom(project: alpha, name: "Web")
        _ = try RoomStore.addAgent(project: alpha, name: "b", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: alpha, roomID: web.id)
        let entries = RoomDirectory.scan(root: root)
        #expect(entries.count == 2)
        #expect(entries.map(\.roomName) == ["Main", "Web"])
        #expect(Set(entries.map(\.id)).count == 2)
    }

    @Test func aPausedLeadIsShownPaused() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let alpha = try project(root, "alpha")
        _ = try RoomStore.addAgent(project: alpha, name: "a", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: alpha)
        _ = try RoomStore.addAgent(project: alpha, name: "b", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: alpha)
        try RoomStore.update(project: alpha) { $0.appoint($0.agents[0]) }
        try RoomStore.update(project: alpha) { roster in
            roster.agents[0].isPaused = true
            roster.rooms[0].isPaused = true
        }
        let lead = try #require(RoomDirectory.scan(root: root).first?.lead)
        #expect(lead.name == "a")
        #expect(lead.paused)
    }

    @Test func theCacheServesStaleEntriesUntilTheTTLPasses() throws {
        RoomDirectory.invalidate()
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let alpha = try project(root, "alpha")
        _ = try RoomStore.addAgent(project: alpha, name: "a", roleID: "qa", presetID: "claude",
                                   model: nil, worktree: false, directory: alpha)
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = RoomDirectory.entries(root: root, now: start)
        #expect(first.count == 1)

        // A new room appears: within the TTL the cache still shows the old picture.
        _ = try RoomStore.addRoom(project: alpha, name: "Web")
        #expect(RoomDirectory.entries(root: root, now: start.addingTimeInterval(10)).count == 1)
        #expect(RoomDirectory.entries(root: root, now: start.addingTimeInterval(RoomDirectory.cacheTTL + 1)).count == 2)
        RoomDirectory.invalidate()
    }
}

@Suite struct CrossProjectMailTests {
    @Test func aLetterFromAnotherProjectKeepsItsOriginVisible() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let recipient = try RoomStore.addAgent(project: project, name: "backend", roleID: "backend",
                                               presetID: "claude", model: nil, worktree: false, directory: project)
        let message = try RoomStore.sendCrossProject(project: project, from: "alpha:architect",
                                                      fromTitle: "Architect", to: recipient, text: "Hello")
        let inbox = try #require(RoomStore.readInbox(project: project, agent: "backend"))
        #expect(inbox.contains("from alpha:architect:"))
        #expect(inbox.contains("Hello"))
        let chat = RoomStore.chat(project: project)
        #expect(chat.map(\.from) == ["alpha:architect"])
        #expect(chat.first?.fromTitle == "Architect")
        #expect(chat.first?.text == "Hello")
        #expect(chat.first?.to.first?.name == "backend")
        #expect(message.to.first?.mailboxEnd == inbox.count)
    }
}

// MARK: - Idle agents

@Suite struct IdleHeuristicTests {
    @Test func waitsOnlyWhenQuietUntouchedAndNotAsked() {
        #expect(IdleHeuristic.isWaiting(screen: "› Ask Codex", sinceOutput: 6, sinceInput: 60))
        #expect(!IdleHeuristic.isWaiting(screen: "› Ask Codex", sinceOutput: 1, sinceInput: 60))
        #expect(!IdleHeuristic.isWaiting(screen: "› Ask Codex", sinceOutput: 6, sinceInput: 10))
        #expect(!IdleHeuristic.isWaiting(screen: "Would you like to run the following command?",
                                         sinceOutput: 60, sinceInput: 60))
        #expect(!IdleHeuristic.isWaiting(screen: "Allow once", sinceOutput: 60, sinceInput: 60))
    }
}

// MARK: - Bulk relaunch targets

/// The pure selection behind `relaunchAll`: who gets started, who is skipped as paused and
/// who already runs in a live session. The caller supplies the live session IDs, so no app
/// state is needed here.
@Suite struct RelaunchTargetsTests {
    /// An agent for the selection tests; `paused` sets the agent's own pause flag.
    private func agent(_ name: String, room: String? = nil, session: String? = nil,
                       paused: Bool? = nil) -> RoomAgent {
        var agent = RoomAgent(name: name, roleID: "qa", presetID: "claude", model: nil,
                              worktree: false, directory: "/tmp", sessionID: session, roomID: room)
        agent.isPaused = paused
        return agent
    }

    @Test func closedUnpausedAgentsAreLaunched() {
        let roster = Roster(agents: [agent("backend"), agent("frontend")])
        let targets = roster.relaunchTargets(liveSessionIDs: [])
        #expect(targets.launch.map(\.name) == ["backend", "frontend"])
        #expect(targets.paused.isEmpty)
        #expect(targets.running.isEmpty)
    }

    @Test func anAgentWhoseSessionIsAliveIsRunning() {
        let roster = Roster(agents: [agent("backend", session: "s1"), agent("frontend", session: "s2")])
        let targets = roster.relaunchTargets(liveSessionIDs: ["s1"])
        #expect(targets.running.map(\.name) == ["backend"])
        #expect(targets.launch.map(\.name) == ["frontend"])
        #expect(targets.paused.isEmpty)
    }

    @Test func anAgentWithoutASessionIsNotRunning() {
        // A recorded session that is not in the live set means the session closed.
        let roster = Roster(agents: [agent("backend", session: "gone")])
        let targets = roster.relaunchTargets(liveSessionIDs: ["s1"])
        #expect(targets.launch.map(\.name) == ["backend"])
        #expect(targets.running.isEmpty)
    }

    @Test func aPausedAgentIsSkipped() {
        let roster = Roster(agents: [agent("backend", paused: true), agent("frontend")])
        let targets = roster.relaunchTargets(liveSessionIDs: [])
        #expect(targets.paused.map(\.name) == ["backend"])
        #expect(targets.launch.map(\.name) == ["frontend"])
        #expect(targets.running.isEmpty)
    }

    @Test func anAgentOfAPausedRoomIsSkipped() {
        var web = Room(id: "web", name: "Web")
        web.isPaused = true
        let roster = Roster(rooms: [.main, web],
                            agents: [agent("backend", room: "web"), agent("frontend")])
        let targets = roster.relaunchTargets(liveSessionIDs: [])
        #expect(targets.paused.map(\.name) == ["backend"])
        #expect(targets.launch.map(\.name) == ["frontend"])
    }

    @Test func aLiveSessionWinsOverAPause() {
        // Paused yet its session is alive: it runs, it is not paused, and it stays untouched.
        let roster = Roster(agents: [agent("backend", session: "s1", paused: true)])
        let targets = roster.relaunchTargets(liveSessionIDs: ["s1"])
        #expect(targets.running.map(\.name) == ["backend"])
        #expect(targets.paused.isEmpty)
        #expect(targets.launch.isEmpty)
    }

    @Test func aRoomSelectsOnlyItsOwnAgents() {
        let web = Room(id: "web", name: "Web")
        let roster = Roster(rooms: [.main, web],
                            agents: [agent("backend", room: "web"), agent("frontend"), agent("qa", room: "web")])
        let room = roster.relaunchTargets(in: "web", liveSessionIDs: [])
        #expect(room.launch.map(\.name) == ["backend", "qa"])
        #expect(room.paused.isEmpty)
        #expect(room.running.isEmpty)
        let all = roster.relaunchTargets(liveSessionIDs: [])
        #expect(all.launch.map(\.name) == ["backend", "frontend", "qa"])
    }

    @Test func mixedStatesAreSortedIntoTheRightBuckets() {
        var web = Room(id: "web", name: "Web")
        web.isPaused = true
        let roster = Roster(rooms: [.main, web], agents: [
            agent("alive", session: "s1"),        // live session → running
            agent("closed", session: "s2"),       // session not alive → launch
            agent("fresh"),                       // no session → launch
            agent("alone-paused", paused: true),  // paused agent → paused
            agent("in-paused-room", room: "web"), // paused room → paused
        ])
        let targets = roster.relaunchTargets(liveSessionIDs: ["s1"])
        #expect(targets.running.map(\.name) == ["alive"])
        #expect(targets.launch.map(\.name) == ["closed", "fresh"])
        #expect(targets.paused.map(\.name) == ["alone-paused", "in-paused-room"])
    }

    @Test func aTaskIsOfferedToRunningAgentsOfItsRoom() {
        let roster = Roster(rooms: [.main, Room(id: "web", name: "Web")], agents: [
            agent("main-on"), agent("main-off"), agent("web-on", room: "web"), agent("web-off", room: "web"),
        ])
        let id = Dictionary(uniqueKeysWithValues: roster.agents.map { ($0.name, $0.id) })
        let active: Set<String> = [id["main-on"]!, id["web-on"]!]
        func names(_ room: String?, current: String? = nil) -> [String] {
            roster.assignable(in: room, active: active, current: current.flatMap { id[$0] }).map(\.name)
        }
        #expect(names(nil) == ["main-on", "web-on"])
        #expect(names("web") == ["web-on"])
        #expect(names(nil, current: "main-off") == ["main-on", "main-off", "web-on"])
        #expect(names("web", current: "main-off") == ["web-on"])
        #expect(roster.assignable(in: nil, active: [], current: nil).isEmpty)
    }
}

@Test func protocolTextConfinesTheAgentToItsWorkingFolder() {
    let text = RoomStore.protocolText(projectDirectory: "/p/app", agentName: "a", roleTitle: "Dev", roomName: "Main",
                                      workingDirectory: "/p/app-wt")
    #expect(text.contains("Your working folder is /p/app-wt."))
    #expect(text.contains("symbolic links"))
    #expect(RoomStore.protocolText(projectDirectory: "/p/app", agentName: "a", roleTitle: "Dev", roomName: "Main")
        .contains("Your working folder is /p/app."))
}
