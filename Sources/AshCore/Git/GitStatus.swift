import Foundation

public struct GitStatus: Sendable, Equatable {
    public var repositoryRoot: String
    /// `nil` when HEAD is detached.
    public var branch: String?
    public var headCommit: String?
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    public var staged = 0
    public var modified = 0
    public var untracked = 0
    public var conflicted = 0
    /// The directory is a linked worktree (`git worktree add`), not the main checkout.
    public var isLinkedWorktree = false

    public var isDirty: Bool { staged + modified + untracked + conflicted > 0 }
}

public enum GitInspector {
    /// Reads repository state for `directory`, or `nil` if it is not inside a git work tree.
    /// Runs `git` synchronously; call it off the main thread.
    public static func status(at directory: String) -> GitStatus? {
        guard let root = run(["rev-parse", "--show-toplevel"], in: directory)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !root.isEmpty,
              let porcelain = run(["status", "--porcelain=v2", "--branch"], in: directory)
        else { return nil }

        var status = parsePorcelainV2(porcelain, repositoryRoot: root)
        status.isLinkedWorktree = isLinkedWorktree(root: root)
        return status
    }

    static func parsePorcelainV2(_ output: String, repositoryRoot: String) -> GitStatus {
        var status = GitStatus(repositoryRoot: repositoryRoot)
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let tag = fields.first else { continue }
            switch tag {
            case "#":
                guard fields.count >= 3 else { continue }
                switch fields[1] {
                case "branch.oid": status.headCommit = fields[2] == "(initial)" ? nil : String(fields[2])
                case "branch.head": status.branch = fields[2] == "(detached)" ? nil : String(fields[2])
                case "branch.upstream": status.upstream = String(fields[2])
                case "branch.ab":
                    status.ahead = Int(fields[2].dropFirst()) ?? 0
                    if fields.count >= 4 { status.behind = Int(fields[3].dropFirst()) ?? 0 }
                default: break
                }
            case "1", "2":
                guard fields.count >= 2 else { continue }
                let xy = Array(fields[1])
                if xy.count == 2 {
                    if xy[0] != "." { status.staged += 1 }
                    if xy[1] != "." { status.modified += 1 }
                }
            case "u": status.conflicted += 1
            case "?": status.untracked += 1
            default: break
            }
        }
        return status
    }

    /// In a linked worktree `.git` is a file pointing into `<main>/.git/worktrees/<name>`.
    private static func isLinkedWorktree(root: String) -> Bool {
        let dotGit = URL(fileURLWithPath: root).appendingPathComponent(".git")
        guard let contents = try? String(contentsOf: dotGit, encoding: .utf8) else { return false }
        return contents.hasPrefix("gitdir:") && contents.contains("/worktrees/")
    }

    private static func run(_ arguments: [String], in directory: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory] + arguments
        var environment = ProcessInfo.processInfo.environment
        // A monitor must never take index.lock and race with the user's own git commands.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
