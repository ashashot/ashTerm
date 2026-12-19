import Foundation

// Standalone check for ProjectMemory (the app target cannot be imported by the test target).
// Run from the repository root:
//   { printf "import Foundation\nimport CryptoKit\n"; sed -n "/ProjectMemory begin/,/ProjectMemory end/p" Sources/AshTermApp/Views/ProjectRoomSheet.swift; } > /tmp/memory.swift
//   swiftc -parse-as-library /tmp/memory.swift Tests/Standalone/ProjectMemoryTests.swift -o /tmp/memory-check && /tmp/memory-check

/// A temporary storage root: tests never touch the user's real Application Support.
let root = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-memory-\(UUID().uuidString)")

func tempProject() -> String {
    "/tmp/ashterm-fake-project-\(UUID().uuidString)"
}

@main struct Check {
    static var failures = 0
    static func expect(_ ok: Bool, _ name: String) {
        print(ok ? "ok   " : "FAIL ", name)
        if !ok { failures += 1 }
    }

    static func throwsFailure(_ expected: ProjectMemory.Failure, _ body: () throws -> Void) -> Bool {
        do { try body(); return false } catch let error as ProjectMemory.Failure { return "\(error)" == "\(expected)" } catch { return false }
    }

    static func main() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let project = tempProject()

        expect((try ProjectMemory.load(project: project, root: root)).isEmpty, "a new project has an empty memory")
        expect(ProjectMemory.context(project: project, root: root) == "", "and no context")

        let a = try ProjectMemory.add(project: project, root: root, kind: .decision, text: "  Use SQLite  ", now: Date(timeIntervalSince1970: 100))
        let b = try ProjectMemory.add(project: project, root: root, kind: .problem, text: "Build is slow\non CI", now: Date(timeIntervalSince1970: 200))
        let loaded = try ProjectMemory.load(project: project, root: root)
        expect(loaded.map(\.text) == ["Use SQLite", "Build is slow\non CI"], "entries survive a reload, trimmed")
        expect(loaded.allSatisfy { !$0.isShared }, "new entries are private")
        expect(ProjectMemory.context(project: project, root: root) == "", "nothing is shared by itself")

        try ProjectMemory.edit(project: project, root: root, id: a.id, shared: true, now: Date(timeIntervalSince1970: 300))
        try ProjectMemory.edit(project: project, root: root, id: b.id, text: "Build is slow on CI", shared: true, now: Date(timeIntervalSince1970: 250))
        expect(ProjectMemory.context(project: project, root: root) == "Project memory:\n- Decision: Use SQLite\n- Problem: Build is slow on CI",
               "only shared entries, newest edit first, on single lines")

        try ProjectMemory.edit(project: project, root: root, id: a.id, shared: false)
        expect(!ProjectMemory.context(project: project, root: root).contains("SQLite"), "unsharing takes an entry out")
        try ProjectMemory.edit(project: project, root: root, id: b.id, kind: .result)
        expect(ProjectMemory.context(project: project, root: root).contains("Result: Build is slow"), "the type can change")

        try ProjectMemory.remove(project: project, root: root, id: b.id)
        expect((try ProjectMemory.load(project: project, root: root)).map(\.id) == [a.id], "removing deletes one entry")

        expect(throwsFailure(.emptyText) { try ProjectMemory.add(project: project, root: root, kind: .result, text: " \n ") }, "empty text is refused")
        expect(throwsFailure(.emptyText) { try ProjectMemory.edit(project: project, root: root, id: a.id, text: "") }, "emptying an entry is refused")
        expect(throwsFailure(.missing) { try ProjectMemory.edit(project: project, root: root, id: "nope", text: "x") }, "editing a missing entry fails")
        expect(throwsFailure(.missing) { try ProjectMemory.remove(project: project, root: root, id: "nope") }, "removing a missing entry fails")

        // The limit.
        let many = (0..<50).map { i in
            ProjectMemory.Entry(id: "\(i)", kind: .requirement, text: String(repeating: "x", count: 100),
                                createdAt: Date(), updatedAt: Date(timeIntervalSince1970: Double(i)), isShared: true)
        }
        let limited = ProjectMemory.context(of: many)
        expect(limited.count <= 2000 && limited.count > 1800, "the context stays within 2000 characters and is well used")
        let huge = [ProjectMemory.Entry(id: "h", kind: .decision, text: String(repeating: "y", count: 5000),
                                        createdAt: Date(), updatedAt: Date(), isShared: true)]
        let cut = ProjectMemory.context(of: huge)
        expect(cut.count <= 2000 && cut.hasSuffix("…") && cut.contains("Decision: yyy"), "one huge entry is cut, not dropped")
        let mixed = [huge[0], ProjectMemory.Entry(id: "s", kind: .result, text: "short", createdAt: Date(),
                                                  updatedAt: Date(timeIntervalSince1970: 0), isShared: true)]
        expect(ProjectMemory.context(of: mixed, limit: 100).contains("short"), "a long entry does not push out a short one")
        expect(ProjectMemory.contextSize(of: huge) > 2000 && ProjectMemory.contextSize(of: many) > 2000, "the size tells when entries are left out")
        expect(ProjectMemory.contextSize(of: [mixed[1]]) == ProjectMemory.context(of: [mixed[1]]).count, "and matches the context while all fit")
        expect(ProjectMemory.contextSize(of: []) == 0, "nothing shared needs nothing")

        // Suggestions from agents.
        let suggested = tempProject()
        try ProjectMemory.add(project: suggested, root: root, kind: .decision, text: "From an agent", author: "dev")
        expect((try ProjectMemory.load(project: suggested, root: root)).map(\.author) == ["dev"], "a suggestion keeps its author")
        expect(ProjectMemory.context(project: suggested, root: root) == "", "and stays private until the user shares it")
        let old = #"[{"id":"o","kind":"result","text":"old","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z","isShared":true}]"#
        try Data(old.utf8).write(to: ProjectMemory.url(for: suggested, root: root))
        expect((try ProjectMemory.load(project: suggested, root: root)).map(\.text) == ["old"], "files without authors still load")
        expect(ProjectMemory.context(of: [ProjectMemory.Entry(id: "t", kind: .decision, text: "x", createdAt: Date(),
                                                              updatedAt: Date(), isShared: false)]) == "", "private entries give an empty context")

        // A damaged file is reported and left alone.
        try Data("{broken".utf8).write(to: ProjectMemory.url(for: project, root: root))
        expect(throwsFailure(.unreadable) { _ = try ProjectMemory.load(project: project, root: root) }, "a damaged file is reported")
        expect(throwsFailure(.unreadable) { try ProjectMemory.add(project: project, root: root, kind: .result, text: "x") }, "and not overwritten by a new entry")
        expect((try? String(contentsOf: ProjectMemory.url(for: project, root: root), encoding: .utf8)) == "{broken", "the damaged file stays as it was")
        expect(ProjectMemory.context(project: project, root: root) == "", "a damaged file gives an empty context")

        // Concurrent writers do not lose entries.
        let shared = tempProject()
                DispatchQueue.concurrentPerform(iterations: 20) { i in
            _ = try? ProjectMemory.add(project: shared, root: root, kind: .result, text: "entry \(i)")
        }
        expect((try ProjectMemory.load(project: shared, root: root)).count == 20, "twenty concurrent adds all land")

        // Storage lives under the injected root, named by a hash, and never inside the project.
        let dir = ProjectMemory.directory(for: project, root: root)
        expect(dir.deletingLastPathComponent().path == root.path, "memory sits directly under the root")
        expect(dir.lastPathComponent.count == 64 && dir.lastPathComponent.allSatisfy(\.isHexDigit), "in a folder named by a SHA-256")
        expect(!FileManager.default.fileExists(atPath: project), "nothing is created inside the project")
        expect(ProjectMemory.directory(for: project + "/", root: root) == dir, "a trailing slash names the same folder")
        expect(ProjectMemory.directory(for: tempProject(), root: root) != dir, "another project gets another folder")
        expect(ProjectMemory.defaultRoot.path.hasSuffix("Application Support/ashTerm/project-memory"), "the default root is in Application Support")
        let mode = (try? FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int) ?? 0
        expect(mode == 0o700, "the folder is private to the user")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
