import Foundation

// Standalone check for ProjectMemory (the app target cannot be imported by the test target).
// Run from the repository root:
//   { echo "import Foundation"; sed -n "/ProjectMemory begin/,/ProjectMemory end/p" Sources/AshTermApp/Views/ProjectRoomSheet.swift; } > /tmp/memory.swift
//   swiftc -parse-as-library /tmp/memory.swift Tests/Standalone/ProjectMemoryTests.swift -o /tmp/memory-check && /tmp/memory-check

func tempProject() -> String {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-memory-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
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
        let project = tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }

        expect((try ProjectMemory.load(project: project)).isEmpty, "a new project has an empty memory")
        expect(ProjectMemory.context(project: project) == "", "and no context")

        let a = try ProjectMemory.add(project: project, kind: .decision, text: "  Use SQLite  ", now: Date(timeIntervalSince1970: 100))
        let b = try ProjectMemory.add(project: project, kind: .problem, text: "Build is slow\non CI", now: Date(timeIntervalSince1970: 200))
        let loaded = try ProjectMemory.load(project: project)
        expect(loaded.map(\.text) == ["Use SQLite", "Build is slow\non CI"], "entries survive a reload, trimmed")
        expect(loaded.allSatisfy { !$0.isShared }, "new entries are private")
        expect(ProjectMemory.context(project: project) == "", "nothing is shared by itself")

        try ProjectMemory.edit(project: project, id: a.id, shared: true, now: Date(timeIntervalSince1970: 300))
        try ProjectMemory.edit(project: project, id: b.id, text: "Build is slow on CI", shared: true, now: Date(timeIntervalSince1970: 250))
        expect(ProjectMemory.context(project: project) == "Project memory:\n- Decision: Use SQLite\n- Problem: Build is slow on CI",
               "only shared entries, newest edit first, on single lines")

        try ProjectMemory.edit(project: project, id: a.id, shared: false)
        expect(!ProjectMemory.context(project: project).contains("SQLite"), "unsharing takes an entry out")
        try ProjectMemory.edit(project: project, id: b.id, kind: .result)
        expect(ProjectMemory.context(project: project).contains("Result: Build is slow"), "the type can change")

        try ProjectMemory.remove(project: project, id: b.id)
        expect((try ProjectMemory.load(project: project)).map(\.id) == [a.id], "removing deletes one entry")

        expect(throwsFailure(.emptyText) { try ProjectMemory.add(project: project, kind: .result, text: " \n ") }, "empty text is refused")
        expect(throwsFailure(.emptyText) { try ProjectMemory.edit(project: project, id: a.id, text: "") }, "emptying an entry is refused")
        expect(throwsFailure(.missing) { try ProjectMemory.edit(project: project, id: "nope", text: "x") }, "editing a missing entry fails")
        expect(throwsFailure(.missing) { try ProjectMemory.remove(project: project, id: "nope") }, "removing a missing entry fails")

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
        expect(ProjectMemory.context(of: [ProjectMemory.Entry(id: "t", kind: .decision, text: "x", createdAt: Date(),
                                                              updatedAt: Date(), isShared: false)]) == "", "private entries give an empty context")

        // A damaged file is reported and left alone.
        try Data("{broken".utf8).write(to: ProjectMemory.url(for: project))
        expect(throwsFailure(.unreadable) { _ = try ProjectMemory.load(project: project) }, "a damaged file is reported")
        expect(throwsFailure(.unreadable) { try ProjectMemory.add(project: project, kind: .result, text: "x") }, "and not overwritten by a new entry")
        expect((try? String(contentsOf: ProjectMemory.url(for: project), encoding: .utf8)) == "{broken", "the damaged file stays as it was")
        expect(ProjectMemory.context(project: project) == "", "a damaged file gives an empty context")

        // Concurrent writers do not lose entries.
        let shared = tempProject()
        defer { try? FileManager.default.removeItem(atPath: shared) }
        DispatchQueue.concurrentPerform(iterations: 20) { i in
            _ = try? ProjectMemory.add(project: shared, kind: .result, text: "entry \(i)")
        }
        expect((try ProjectMemory.load(project: shared)).count == 20, "twenty concurrent adds all land")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
