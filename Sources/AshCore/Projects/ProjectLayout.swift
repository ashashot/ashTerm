import Foundation

/// A part of a project that lives in its own folder, so code, builds, servers and databases never mix.
public enum ProjectArea: String, CaseIterable, Sendable, Hashable {
    case app, web, server, database, docs, scripts

    /// Folder name relative to the project root.
    public var folder: String {
        switch self {
        case .app: "app"
        case .web: "web"
        case .server: "server"
        case .database: "db"
        case .docs: "docs"
        case .scripts: "scripts"
        }
    }

    /// One line for the folder's README and the structure document.
    public var purpose: String {
        switch self {
        case .app: "Application source code (client, desktop or mobile)."
        case .web: "Web front end."
        case .server: "Server and API code."
        case .database: "Migrations and schema. Local data lives in db/data and is not committed."
        case .docs: "Project documents: rules, structure, decisions."
        case .scripts: "Helper scripts for build, run and deploy."
        }
    }

    /// Subfolders created with the area.
    var subfolders: [String] { self == .database ? ["migrations"] : [] }

    /// Paths of this area that stay out of Git.
    var ignored: [String] {
        switch self {
        case .database: ["db/data/"]
        case .web: ["web/node_modules/", "web/dist/"]
        case .server: ["server/.venv/", "server/node_modules/"]
        default: []
        }
    }
}

/// The folder structure every project follows: one root that holds the code, the build output,
/// the agents' worktrees and their working files, and one named folder per service.
public enum ProjectLayout {
    /// Folders every project has, whatever its template.
    public static let commonIgnored = [".DS_Store", ".build/", "build/", "dist/", ".worktrees/", ".ashterm/", ".env", ".env.*"]

    public enum LayoutError: Error, CustomStringConvertible, Equatable {
        case invalidServiceName(String)
        public var description: String {
            switch self {
            case .invalidServiceName(let name): "“\(name)” is not a valid service name: use letters, digits, “-” and “_”."
            }
        }
    }

    /// Creates the missing folders of `areas` and the rules document, and adds the missing lines to
    /// `.gitignore`. Safe to run again: existing files and folders are never changed or removed.
    /// - Returns: the paths (relative to `root`) that were created.
    @discardableResult
    public static func scaffold(at root: URL, areas: [ProjectArea], extraIgnored: [String] = []) throws -> [String] {
        var created: [String] = []
        let all = Array(Set(areas + [.docs])).sorted { $0.rawValue < $1.rawValue }
        for area in all {
            created += try makeFolder(area.folder, purpose: area.purpose, in: root)
            for sub in area.subfolders { created += try makeFolder(area.folder + "/" + sub, purpose: nil, in: root) }
        }
        try appendMissing(commonIgnored + all.flatMap(\.ignored) + extraIgnored, to: root.appendingPathComponent(".gitignore"))
        try ensureInfoExclude(root)
        created += try writeIfMissing(rules, at: "docs/RULES.md", in: root)
        try refreshStructure(at: root)
        return created
    }

    /// Adds `services/<name>/` for another service of the project (a bot, a worker, a second API)
    /// and updates the structure document.
    /// - Returns: the service folder, relative to `root`.
    @discardableResult
    public static func addService(named name: String, purpose: String? = nil, at root: URL) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, clean.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            throw LayoutError.invalidServiceName(name)
        }
        let folder = "services/" + clean
        try makeFolder(folder, purpose: purpose ?? "The \(clean) service: its code, config and notes.", in: root)
        try makeFolder("services", purpose: nil, in: root, readme: false)
        try appendMissing(commonIgnored + ["services/\(clean)/node_modules/", "services/\(clean)/.venv/"],
                          to: root.appendingPathComponent(".gitignore"))
        try ensureInfoExclude(root)
        try refreshStructure(at: root)
        return folder
    }

    /// Folders of the project that the structure document lists, relative to `root`.
    public static func presentFolders(at root: URL) -> [String] {
        let fileManager = FileManager.default
        var result = ProjectArea.allCases.map(\.folder).filter { fileManager.fileExists(atPath: root.appendingPathComponent($0).path) }
        let services = (try? fileManager.contentsOfDirectory(atPath: root.appendingPathComponent("services").path)) ?? []
        result += services.filter { !$0.hasPrefix(".") }.sorted().map { "services/" + $0 }
        return result
    }

    // MARK: Files

    private static let rules = """
    # Project rules

    - Everything of the project stays inside this folder: code, builds, worktrees, agent files.
    - Agents work in `.worktrees/<branch>`, never in a folder next to the project.
    - Build output goes to `build/` or `.build/`; it is not committed.
    - Secrets live in `.env` files that are not committed.
    - Every service has its own folder (`server/`, `web/`, `services/<name>/`); a new service is added
      as a new folder and listed in `docs/STRUCTURE.md`.
    - Every command that must keep running for local work is listed in ashTerm's Services tab:
      `ashterm services add NAME "COMMAND" [--folder PATH] [--port N]`.
    - The user interface is in English unless the project says otherwise.
    - One finished feature is one commit; the version is raised by SemVer: fix → patch, feature → minor,
      breaking change → major.
    """

    private static func refreshStructure(at root: URL) throws {
        var lines = ["# Structure", "", "Generated by ashTerm from the folders that exist. Add notes to each folder's README.md.", ""]
        for folder in presentFolders(at: root) {
            let readme = root.appendingPathComponent(folder + "/README.md")
            let note = (try? String(contentsOf: readme, encoding: .utf8))?
                .split(separator: "\n").dropFirst().first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
            lines.append("- `\(folder)/`" + (note.map { " — " + $0 } ?? ""))
        }
        lines += ["- `.worktrees/` — agents' git worktrees (not committed)", "- `build/`, `.build/` — build output (not committed)", ""]
        let url = root.appendingPathComponent("docs/STRUCTURE.md")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    @discardableResult
    private static func makeFolder(_ relative: String, purpose: String?, in root: URL, readme: Bool = true) throws -> [String] {
        let url = root.appendingPathComponent(relative)
        var created: [String] = []
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            created.append(relative)
        }
        if readme, let purpose {
            created += try writeIfMissing("# \(url.lastPathComponent)\n\n\(purpose)\n", at: relative + "/README.md", in: root)
        }
        return created
    }

    private static func writeIfMissing(_ text: String, at relative: String, in root: URL) throws -> [String] {
        let url = root.appendingPathComponent(relative)
        guard !FileManager.default.fileExists(atPath: url.path) else { return [] }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (text.hasSuffix("\n") ? text : text + "\n").write(to: url, atomically: true, encoding: .utf8)
        return [relative]
    }

    private static func appendMissing(_ entries: [String], to file: URL) throws {
        let current = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let present = Set(current.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        let missing = entries.filter { !present.contains($0) }
        guard !missing.isEmpty else { return }
        let separator = current.isEmpty || current.hasSuffix("\n") ? "" : "\n"
        try (current + separator + missing.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// In a repository, keeps `.worktrees/` out of `git status` even if `.gitignore` is not committed.
    private static func ensureInfoExclude(_ root: URL) throws {
        let info = root.appendingPathComponent(".git/info")
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else { return }
        try FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)
        try appendMissing([".worktrees/"], to: info.appendingPathComponent("exclude"))
    }
}
