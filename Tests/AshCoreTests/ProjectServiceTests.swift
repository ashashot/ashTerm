import Darwin
import Foundation
import Testing
@testable import AshCore

@Suite("Project services")
struct ProjectServiceTests {
    private func project(_ files: [String: String] = [:]) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("services-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return root.path
    }

    @Test func savesReplacesAndRemoves() throws {
        let root = try project(["web/index.html": ""])
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(try ProjectServiceStore.load(project: root).isEmpty)
        var web = ProjectService(name: " Web ", command: " npm run dev ", folder: "web", port: 3000)
        try ProjectServiceStore.save(web, project: root)
        try ProjectServiceStore.save(ProjectService(name: "API", command: "go run ."), project: root)
        #expect(try ProjectServiceStore.load(project: root).map(\.name) == ["Web", "API"])
        web.port = nil
        try ProjectServiceStore.save(web, project: root)
        let saved = try ProjectServiceStore.load(project: root)
        #expect(saved.count == 2 && saved[0].port == nil && saved[0].command == "npm run dev")
        try ProjectServiceStore.remove(id: web.id, project: root)
        #expect(try ProjectServiceStore.load(project: root).map(\.name) == ["API"])
    }

    @Test func aDamagedFileIsNotOverwritten() throws {
        let root = try project([".ashterm/services.json": "{oops"])
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(throws: (any Error).self) {
            try ProjectServiceStore.save(ProjectService(name: "API", command: "run"), project: root)
        }
        #expect(try String(contentsOf: ProjectServiceStore.url(for: root), encoding: .utf8) == "{oops")
    }

    @Test func refusesWhatCannotRun() throws {
        let root = try project()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try FileManager.default.createSymbolicLink(atPath: root + "/out", withDestinationPath: "/usr")
        func problem(_ service: ProjectService) -> ProjectService.Invalid? {
            do { _ = try service.validated(in: root); return nil } catch { return error as? ProjectService.Invalid }
        }
        #expect(problem(.init(name: " ", command: "run")) == .name)
        #expect(problem(.init(name: "A", command: "")) == .command)
        #expect(problem(.init(name: "A", command: "run\nrm x")) == .command)
        #expect(problem(.init(name: "A", command: "run", port: 70000)) == .port)
        for folder in ["..", "missing", "out"] {
            #expect(problem(.init(name: "A", command: "run", folder: folder)) == .folder(folder))
        }
        #expect(problem(.init(name: "A", command: "run")) == nil)
    }

    @Test func followsARunFromStartToEnd() {
        let start = Date(timeIntervalSince1970: 1000)
        var run = ServiceRun(startedAt: start)
        func state(_ answers: Bool?, _ seconds: TimeInterval) -> ServiceRun.State {
            run.state(portAnswers: answers, at: start.addingTimeInterval(seconds))
        }
        #expect(state(true, 0) == .starting)
        run.launched()
        #expect(state(nil, 1) == .running)
        #expect(state(false, 1) == .starting)
        #expect(state(false, 61) == .notResponding)
        #expect(state(true, 62) == .running)
        #expect(state(false, 63) == .notResponding)
        run.requestStop()
        #expect(state(true, 64) == .stopping)
        let failed = run.ended(exitCode: 1)
        #expect(!failed && state(true, 65) == .stopped)
    }

    @Test(arguments: [(0, ServiceRun.State.finished, false), (1, .failed(1), true), (nil, .failed(nil), true),
                      (130, .stopped, false), (143, .stopped, false)] as [(Int?, ServiceRun.State, Bool)])
    func tellsAFailureFromAnEnd(code: Int?, expected: ServiceRun.State, isFailure: Bool) {
        var run = ServiceRun()
        run.launched()
        let failed = run.ended(exitCode: code)
        // What the user runs in the terminal afterwards does not change the outcome.
        let failedAgain = run.ended(exitCode: 2)
        let state = run.state(portAnswers: true, at: Date())
        #expect(failed == isFailure && !failedAgain && state == expected)
        #expect(!expected.isLive)
    }

    @Test func suggestsServicesFromManifests() throws {
        let root = try project([
            "compose.yaml": "", "pnpm-lock.yaml": "",
            "web/package.json": #"{"scripts": {"dev": "vite --port 5173", "start": "x", "build": "y"}}"#,
            "server/manage.py": "", "server/.venv/bin/python": "",
            "services/bot/package.json": #"{"scripts": {"start": "node bot.js"}}"#,
            "services/bot/package-lock.json": "",
            "worker/Procfile": "jobs: rake work\nweb: PORT=4000 bin/web\n# note",
            "lib/package.json": #"{"scripts": {"build": "tsc"}}"#,
            "node_modules/package.json": #"{"scripts": {"dev": "x"}}"#,
        ])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let found = ServiceSuggestions.find(in: root)
        let lines = found.map { "\($0.name)|\($0.command)|\($0.folder)|\($0.port ?? 0)" }
        #expect(lines == [
            "Docker Compose|docker compose up||0",
            "server|.venv/bin/python manage.py runserver|server|8000",
            "bot|npm run start|services/bot|0",
            "web|pnpm run dev|web|5173",
            "jobs|rake work|worker|0",
            "web|PORT=4000 bin/web|worker|4000",
        ])
        #expect(ServiceSuggestions.missing(from: [found[3]], in: root).count == 5)
    }

    @Test(arguments: [("next dev -p 3001", 3001), ("vite --port=80", 80), ("PORT=99999 x", nil), ("cp -pr a", nil), ("next dev", nil)] as [(String, Int?)])
    func readsThePort(command: String, expected: Int?) {
        #expect(ServiceSuggestions.port(in: command) == expected)
    }

    @Test func readsTheCommandLine() throws {
        #expect(try ServiceCommand(arguments: []) == .list)
        #expect(try ServiceCommand(arguments: ["add", "Web", "npm run dev -- --port 3000", "--folder", "web", "--port", "3000"])
            == .add(name: "Web", command: "npm run dev -- --port 3000", folder: "web", port: 3000))
        #expect(try ServiceCommand(arguments: ["remove", "Web"]) == .remove(name: "Web"))
        for wrong in [["add", "Web"], ["add", "Web", "npm", "run"], ["add", "Web", "x", "--port"], ["add", "Web", "x", "--port", "a"],
                      ["remove"], ["start", "Web"]] {
            #expect(throws: ServiceCommand.Failure.self) { try ServiceCommand(arguments: wrong) }
        }
    }

    @Test func agentsAddUpdateAndRemove() throws {
        let root = try project(["web/index.html": ""])
        defer { try? FileManager.default.removeItem(atPath: root) }
        func run(_ words: String...) throws -> String { try ServiceCommand(arguments: words).run(project: root) }
        #expect(try run() == "no services")
        #expect(try run("add", "Web", "npm run dev", "--folder", "web", "--port", "3000") == "added Web: npm run dev  in web  port 3000")
        let id = try ProjectServiceStore.load(project: root)[0].id
        #expect(try run("add", "web", "npm start", "--folder", "web") == "updated web: npm start  in web")
        #expect(try ProjectServiceStore.load(project: root).map(\.id) == [id])
        #expect(throws: ProjectService.Invalid.folder("../x")) { try run("add", "X", "x", "--folder", "../x") }
        #expect(try run("remove", "WEB") == "removed web")
        #expect(throws: ServiceCommand.Failure.self) { try run("remove", "web") }
    }

    @Test func parallelAddsAreAllKept() async throws {
        let root = try project()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask { _ = try ServiceCommand(arguments: ["add", "s\(index)", "run"]).run(project: root) }
            }
            try await group.waitForAll()
        }
        #expect(try ProjectServiceStore.load(project: root).count == 20)
    }

    @Test func findsTheProjectOfAFolder() throws {
        let root = try project([".ashterm/room.json": "{}", "web/src/a": "", "sub/.git/HEAD": "", "sub/x/a": "",
                                ".worktrees/fix/web/a": ""])
        let bare = try project([".git/HEAD": "", "api/a": ""])
        defer { for path in [root, bare] { try? FileManager.default.removeItem(atPath: path) } }
        for folder in ["", "/web/src", "/sub/x", "/.worktrees/fix/web"] {
            #expect(ServiceCommand.project(containing: root + folder) == root)
        }
        #expect(ServiceCommand.project(containing: bare + "/api") == bare)
        // A home folder with its own .ashterm is not a project.
        #expect(ServiceCommand.project(containing: root + "/web/src", home: root) == root + "/web/src")
    }

    @Test func agentsAreToldToListServices() {
        #expect(ProjectWorkspaceInstructions.text(root: "/p").contains("ashterm services add NAME \"COMMAND\""))
        #expect(RoomStore.protocolText(projectDirectory: "/p", agentName: "a", roleTitle: "Dev", roomName: "Main")
            .contains("ashterm services add"))
    }

    @Test func probesAPort() throws {
        let handle = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                #expect(bind(handle, $0, size) == 0 && listen(handle, 1) == 0 && getsockname(handle, $0, &size) == 0)
            }
        }
        let port = Int(UInt16(bigEndian: address.sin_port))
        #expect(PortProbe.answers(port))
        close(handle)
        #expect(!PortProbe.answers(port))
        #expect(!PortProbe.answers(0) && !PortProbe.answers(70000))
    }
}
