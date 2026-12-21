import Foundation
import Synchronization

public struct GitChange: Sendable, Equatable, Hashable {
    public enum Kind: String, Sendable {
        case added, modified, deleted, renamed, untracked, conflicted
    }

    public let path: String
    public let kind: Kind
    /// Staged in the index (as opposed to only changed in the work tree).
    public let staged: Bool
}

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
    /// Changed files, at most `changeLimit` of them; the counters above cover all.
    public var changes: [GitChange] = []
    public static let changeLimit = 200

    public var isDirty: Bool { staged + modified + untracked + conflicted > 0 }

    mutating func appendChange(_ change: GitChange) {
        if changes.count < Self.changeLimit { changes.append(change) }
    }
}

public enum GitInspector {
    /// One cache shared by every reader of a folder's status — the session monitor and the
    /// project dashboard — so a folder is not read by git twice per tick. Short on purpose:
    /// the working tree changes as agents edit files, and a stale summary must not linger.
    private static let statusCache = Mutex<[String: (status: GitStatus?, checkedAt: Date)]>([:])
    private static let statusTTL: TimeInterval = 3

    /// Reads repository state for `directory`, or `nil` if it is not inside a git work tree.
    /// Runs `git` synchronously; call it off the main thread. Results are cached briefly.
    public static func status(at directory: String) -> GitStatus? {
        let now = Date()
        if let cached = statusCache.withLock({ $0[directory] }),
           now.timeIntervalSince(cached.checkedAt) < statusTTL {
            return cached.status
        }
        let status = compute(at: directory)
        statusCache.withLock { cache in
            // Folders come and go with sessions; a bound keeps the cache from growing forever.
            if cache.count > 128 { cache.removeAll() }
            cache[directory] = (status, now)
        }
        return status
    }

    private static func compute(at directory: String) -> GitStatus? {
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
                    // Path is the 9th field for "1", the 10th for "2" (followed by a tab and the old path).
                    let pathIndex = tag == "1" ? 8 : 9
                    if fields.count > pathIndex {
                        let path = fields[pathIndex...].joined(separator: " ").split(separator: "\t").first.map(String.init) ?? ""
                        let code = xy[0] != "." ? xy[0] : xy[1]
                        let kind: GitChange.Kind = tag == "2" ? .renamed
                            : code == "A" ? .added : code == "D" ? .deleted : .modified
                        status.appendChange(GitChange(path: path, kind: kind, staged: xy[0] != "."))
                    }
                }
            case "u":
                status.conflicted += 1
                if fields.count > 10 {
                    status.appendChange(GitChange(path: fields[10...].joined(separator: " "), kind: .conflicted, staged: false))
                }
            case "?":
                status.untracked += 1
                status.appendChange(GitChange(path: String(line.dropFirst(2)), kind: .untracked, staged: false))
            default: break
            }
        }
        return status
    }

    public struct Commit: Sendable, Equatable, Identifiable {
        public let id: String
        public let date: Date
        public let subject: String
    }

    /// The latest commits of the checked-out branch, newest first.
    public static func recentCommits(at directory: String, limit: Int = 5) -> [Commit] {
        let output = run(["log", "-n", String(limit), "--format=%h%x09%ct%x09%s"], in: directory) ?? ""
        return output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, let time = TimeInterval(fields[1]) else { return nil }
            return Commit(id: String(fields[0]), date: Date(timeIntervalSince1970: time), subject: String(fields[2]))
        }
    }

    public struct WorktreeError: Error, CustomStringConvertible {
        public let description: String
    }

    /// Folder inside a project that holds its linked worktrees.
    public static let worktreesFolder = ".worktrees"

    /// Where the worktree for `branch` goes: `<repo>/.worktrees/<branch>`, so it stays inside the project.
    public static func worktreePath(repositoryRoot: String, branch: String) -> String {
        let suffix = String(branchName(branch).map { $0 == "/" ? "-" : $0 })
        return URL(fileURLWithPath: repositoryRoot).appendingPathComponent(worktreesFolder)
            .appendingPathComponent(suffix).path
    }

    /// Creates a linked worktree inside the repository on a new branch from HEAD, so an agent
    /// can work there without touching the main checkout: `~/code/app` → `~/code/app/.worktrees/<branch>`.
    /// - Returns: the new worktree's path.
    public static func addWorktree(repository directory: String, branch requested: String) throws -> String {
        let branch = branchName(requested)
        guard !branch.isEmpty else { throw WorktreeError(description: "Empty branch name") }
        guard var root = run(["rev-parse", "--show-toplevel"], in: directory)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !root.isEmpty
        else { throw WorktreeError(description: "\(directory) is not a git repository") }
        // Called from a linked worktree: nest the new one under the main checkout, not under itself.
        if isLinkedWorktree(root: root), let common = run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: root)?
            .trimmingCharacters(in: .whitespacesAndNewlines), common.hasSuffix("/.git") {
            root = String(common.dropLast("/.git".count))
        }
        var path = worktreePath(repositoryRoot: root, branch: branch)
        let base = path
        var attempt = 2
        while FileManager.default.fileExists(atPath: path) {
            path = base + "-\(attempt)"
            attempt += 1
        }
        excludeWorktreesFolder(repositoryRoot: root)
        var error = ""
        guard run(["worktree", "add", "-b", branch, path, "HEAD"], in: root, errorOutput: &error) != nil else {
            throw WorktreeError(description: error.isEmpty ? "git worktree add failed" : error.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return path
    }

    /// Keeps `.worktrees/` out of `git status` through the local `.git/info/exclude`, leaving tracked files alone.
    private static func excludeWorktreesFolder(repositoryRoot root: String) {
        let file = URL(fileURLWithPath: root).appendingPathComponent(".git/info/exclude")
        let entry = "/" + worktreesFolder + "/"
        let current = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        guard !current.split(separator: "\n").contains(Substring(entry)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let separator = current.isEmpty || current.hasSuffix("\n") ? "" : "\n"
        try? (current + separator + entry + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// Makes a user-typed name a valid branch: "fix tests!" → "fix-tests".
    public static func branchName(_ name: String) -> String {
        let allowed = name.map { $0.isLetter || $0.isNumber || "-_/.".contains($0) ? $0 : "-" }
        return String(allowed)
            .replacingOccurrences(of: "..", with: "-")
            .split(separator: "/").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-.")) }
            .filter { !$0.isEmpty }
            .joined(separator: "/")
    }

    /// In a linked worktree `.git` is a file pointing into `<main>/.git/worktrees/<name>`.
    private static func isLinkedWorktree(root: String) -> Bool {
        let dotGit = URL(fileURLWithPath: root).appendingPathComponent(".git")
        guard let contents = try? String(contentsOf: dotGit, encoding: .utf8) else { return false }
        return contents.hasPrefix("gitdir:") && contents.contains("/worktrees/")
    }

    private static func run(_ arguments: [String], in directory: String) -> String? {
        var ignored = ""
        return run(arguments, in: directory, errorOutput: &ignored)
    }

    private static func run(_ arguments: [String], in directory: String, errorOutput: inout String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory] + arguments
        var environment = ProcessInfo.processInfo.environment
        // A monitor must never take index.lock and race with the user's own git commands.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        process.environment = environment
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            errorOutput = String(decoding: errorData, as: UTF8.self)
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }
}
