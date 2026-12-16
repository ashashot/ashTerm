import Foundation
// Standalone check for ProjectDiskUsage (the app target cannot be imported by the test target).
// Run from the repository root:
//   { echo 'import Darwin'; sed -n '/ProjectDiskUsage begin/,/ProjectDiskUsage end/p' Sources/AshTermApp/Sessions/SessionMonitor.swift; } > /tmp/usage.swift
//   swiftc -parse-as-library /tmp/usage.swift Tests/Standalone/ProjectDiskUsageTests.swift -o /tmp/usage-check && /tmp/usage-check

@main @MainActor struct Check {
    static var failures = 0
    static func expect(_ ok: Bool, _ name: String) {
        print(ok ? "ok   " : "FAIL ", name)
        if !ok { failures += 1 }
    }

    static var manager: FileManager { .default }

    static func folder() throws -> URL {
        let url = manager.temporaryDirectory.appendingPathComponent("ashterm-usage-\(UUID().uuidString)")
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func write(_ url: URL, bytes: Int) throws {
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
    }

    /// Bytes allocated to one file, as the helper counts them.
    static func allocated(_ url: URL) -> UInt64 {
        var info = stat()
        lstat(url.path, &info)
        return UInt64(info.st_blocks) * 512
    }

    static func main() async throws {
        let base = try folder()
        defer { try? manager.removeItem(at: base) }
        let project = base.appendingPathComponent("project")
        let a = project.appendingPathComponent("a.bin"), b = project.appendingPathComponent("src/b.bin")
        try write(a, bytes: 10_000)
        try write(b, bytes: 70_000)
        let files = allocated(a) + allocated(b)

        let plain = try ProjectDiskUsage.measure(paths: [project.path])
        expect(plain == ProjectDiskUsage(bytes: files, partial: false), "counts allocated bytes of files")
        expect(try ProjectDiskUsage.measure(paths: []) == ProjectDiskUsage(bytes: 0, partial: false), "no roots, nothing")

        try write(project.appendingPathComponent(".ashterm/inbox/qa.md"), bytes: 50_000)
        try write(project.appendingPathComponent("src/.ashterm/x"), bytes: 50_000)
        expect(try ProjectDiskUsage.measure(paths: [project.path]).bytes == files, ".ashterm folders are skipped")

        let outside = base.appendingPathComponent("outside")
        try write(outside.appendingPathComponent("big.bin"), bytes: 200_000)
        try manager.createSymbolicLink(at: project.appendingPathComponent("link"), withDestinationURL: outside)
        let linked = try ProjectDiskUsage.measure(paths: [project.path])
        expect(linked.bytes < files + 100_000 && !linked.partial, "symlinks are not followed")

        let nested = project.appendingPathComponent("src")
        let twice = try ProjectDiskUsage.measure(paths: [project.path, nested.path, project.path + "/"])
        expect(twice.bytes == linked.bytes, "a nested or repeated root is walked once")

        let worktree = base.appendingPathComponent("worktree")
        let w = worktree.appendingPathComponent("w.bin")
        try write(w, bytes: 30_000)
        let both = try ProjectDiskUsage.measure(paths: [project.path, worktree.path])
        expect(both.bytes == linked.bytes + allocated(w), "worktree roots outside the project are added")

        try manager.linkItem(at: a, to: project.appendingPathComponent("a-hard.bin"))
        expect(try ProjectDiskUsage.measure(paths: [project.path]).bytes == linked.bytes, "hard links count once")

        let missing = try ProjectDiskUsage.measure(paths: [project.path, base.appendingPathComponent("nope").path])
        expect(missing.partial && missing.bytes == linked.bytes, "a missing root makes the result partial")

        let locked = project.appendingPathComponent("locked")
        try write(locked.appendingPathComponent("secret.bin"), bytes: 40_000)
        chmod(locked.path, 0)
        let unreadable = try ProjectDiskUsage.measure(paths: [project.path])
        chmod(locked.path, 0o755)
        expect(unreadable.partial && unreadable.bytes == linked.bytes, "an unreadable folder makes the result partial")

        let task = Task { () throws -> ProjectDiskUsage in
            withUnsafeCurrentTask { $0?.cancel() }
            return try ProjectDiskUsage.measure(paths: [project.path])
        }
        do {
            _ = try await task.value
            expect(false, "cancellation stops the walk")
        } catch {
            expect(error is CancellationError, "cancellation stops the walk")
        }

        print(failures == 0 ? "all passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
