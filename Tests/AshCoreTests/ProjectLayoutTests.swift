import Foundation
import Testing
@testable import AshCore

struct ProjectLayoutTests {
    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-layout-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func scaffoldsAreasRulesAndIgnore() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try ProjectLayout.scaffold(at: root, areas: [.web, .server, .database])
        for path in ["web/README.md", "server/README.md", "db/migrations", "docs/RULES.md", "docs/STRUCTURE.md"] {
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path), "\(path)")
        }
        let ignore = try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8)
        for line in [".worktrees/", ".ashterm/", "build/", "db/data/", "web/node_modules/"] {
            #expect(ignore.split(separator: "\n").contains(Substring(line)), "\(line)")
        }
    }

    @Test func scaffoldKeepsExistingFilesAndIsRepeatable() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try "mine\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("server"), withIntermediateDirectories: true)
        try "custom".write(to: root.appendingPathComponent("server/README.md"), atomically: true, encoding: .utf8)
        try ProjectLayout.scaffold(at: root, areas: [.server])
        let second = try ProjectLayout.scaffold(at: root, areas: [.server])
        #expect(second.isEmpty)
        #expect(try String(contentsOf: root.appendingPathComponent("server/README.md"), encoding: .utf8) == "custom")
        let ignore = try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8)
        #expect(ignore.hasPrefix("mine\n"))
        #expect(ignore.components(separatedBy: ".worktrees/").count == 2)
    }

    @Test func addServiceCreatesFolderAndListsIt() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try ProjectLayout.scaffold(at: root, areas: [.server])
        let folder = try ProjectLayout.addService(named: "telegram-bot", at: root)
        #expect(folder == "services/telegram-bot")
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("services/telegram-bot/README.md").path))
        let structure = try String(contentsOf: root.appendingPathComponent("docs/STRUCTURE.md"), encoding: .utf8)
        #expect(structure.contains("`services/telegram-bot/`"))
        #expect(structure.contains("`server/`"))
    }

    @Test func rejectsUnsafeServiceNames() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["", "../x", "a/b", "my bot"] {
            #expect(throws: ProjectLayout.LayoutError.self) { try ProjectLayout.addService(named: name, at: root) }
        }
    }
}
