import Foundation

/// What makes a folder look like a project, strongest signals first.
public struct ProjectMarkers: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// `CLAUDE.md`: instructions written for Claude Code.
    public static let claudeMD = ProjectMarkers(rawValue: 1 << 0)
    /// `.claude/`: project settings, commands or agents for Claude Code.
    public static let claudeSettings = ProjectMarkers(rawValue: 1 << 1)
    /// Claude Code has run here: it keeps transcripts for this folder in `~/.claude/projects`.
    public static let claudeHistory = ProjectMarkers(rawValue: 1 << 2)
    /// `AGENTS.md` (Codex and other agents), `GEMINI.md`, Cursor or Copilot instructions.
    public static let otherAgents = ProjectMarkers(rawValue: 1 << 3)
    public static let git = ProjectMarkers(rawValue: 1 << 4)
    /// A build or package manifest: `package.json`, `Package.swift`, `pyproject.toml`, …
    public static let manifest = ProjectMarkers(rawValue: 1 << 5)
    /// The folder is a project room: `.ashterm/room.json` with its agents.
    public static let room = ProjectMarkers(rawValue: 1 << 6)

    public static let claude: ProjectMarkers = [.claudeMD, .claudeSettings, .claudeHistory]
    /// Signs that agents work in the folder. Only these make it a project: plenty of folders
    /// with `.git` or `package.json` are libraries, downloads or experiments.
    public static let agents: ProjectMarkers = [.claudeMD, .claudeSettings, .claudeHistory, .otherAgents, .room]

    public var isClaudeProject: Bool { !isDisjoint(with: .claude) }
    public var isAgentProject: Bool { !isDisjoint(with: .agents) }
}

public struct ProjectNode: Sendable, Identifiable, Hashable {
    public enum Kind: Sendable, Hashable {
        case project(ProjectMarkers)
        /// A plain folder that holds projects, such as a client or company folder.
        case group
    }

    public var id: String { path }
    public let name: String
    public let path: String
    public let kind: Kind
    public let children: [ProjectNode]
    /// When Claude Code last wrote a transcript for this folder.
    public let lastClaudeUse: Date?

    public init(name: String, path: String, kind: Kind, children: [ProjectNode], lastClaudeUse: Date?) {
        self.name = name
        self.path = path
        self.kind = kind
        self.children = children
        self.lastClaudeUse = lastClaudeUse
    }

    public var markers: ProjectMarkers {
        if case .project(let markers) = kind { return markers }
        return []
    }

    /// Every project node in this subtree, this one included; groups themselves are skipped.
    public var projectTree: [ProjectNode] {
        var result: [ProjectNode] = []
        if case .project = kind { result.append(self) }
        for child in children { result += child.projectTree }
        return result
    }

    /// Projects in this subtree, the node itself included.
    public var projectCount: Int {
        if case .project = kind { return 1 }
        return children.reduce(0) { $0 + $1.projectCount }
    }

    /// Most recent Claude activity in this subtree.
    public var latestClaudeUse: Date? {
        ([lastClaudeUse] + children.map(\.latestClaudeUse)).compactMap(\.self).max()
    }
}

/// Finds projects and the folders that group them, under a root such as `~/Sites`.
public enum ProjectScanner {
    private static let agentFiles = ["AGENTS.md", "GEMINI.md", ".cursorrules", ".windsurfrules",
                                     ".github/copilot-instructions.md"]
    private static let agentFolders = [".cursor", ".codex", ".gemini"]
    private static let manifests = [
        "package.json", "Package.swift", "pyproject.toml", "requirements.txt", "setup.py", "Pipfile",
        "Cargo.toml", "go.mod", "Gemfile", "composer.json", "pubspec.yaml", "build.gradle",
        "build.gradle.kts", "pom.xml", "CMakeLists.txt", "deno.json", "project.godot", "Podfile",
    ]
    private static let manifestExtensions = ["xcodeproj", "xcworkspace", "sln", "csproj"]
    /// Never projects or groups, and too big to walk.
    private static let skipped: Set<String> = ["node_modules", "Library", "build", "dist", "DerivedData",
                                                ".build", "Pods", "vendor", "venv", ".venv", "__pycache__"]

    /// - Parameters:
    ///   - root: folder to scan; it is not itself reported.
    ///   - claudeProjects: `~/.claude/projects`, to recognise folders Claude Code has worked in.
    ///   - maxDepth: how many levels of grouping folders to look through.
    public static func scan(root: URL, claudeProjects: URL? = nil, maxDepth: Int = 3) -> [ProjectNode] {
        let history = claudeHistory(claudeProjects)
        return scan(directory: root, depth: 1, maxDepth: maxDepth, history: history)
    }

    private static func scan(directory: URL, depth: Int, maxDepth: Int, history: [String: URL]) -> [ProjectNode] {
        subdirectories(of: directory).compactMap { folder in
            var child = folder
            var found = markers(of: child, history: history)
            // A folder holding nothing but one folder is just a wrapper (`Tool/Tool`,
            // `Client/app/Project`): look through it without spending a level of depth.
            while !found.isAgentProject, let inner = onlySubfolder(of: child) {
                child = inner
                found = markers(of: child, history: history)
            }
            if found.isAgentProject {
                let transcripts = history[claudeKey(child)]
                return ProjectNode(name: child.lastPathComponent, path: child.path, kind: .project(found),
                                   children: [], lastClaudeUse: transcripts.flatMap(latestTranscriptDate))
            }
            guard depth < maxDepth else { return nil }
            let children = scan(directory: child, depth: depth + 1, maxDepth: maxDepth, history: history)
            guard !children.isEmpty else { return nil }
            return ProjectNode(name: child.lastPathComponent, path: child.path, kind: .group,
                               children: children, lastClaudeUse: nil)
        }
        .sorted { lhs, rhs in
            // Groups first, then projects; each alphabetically, as Finder would.
            let lhsGroup = lhs.kind == .group, rhsGroup = rhs.kind == .group
            if lhsGroup != rhsGroup { return lhsGroup }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func markers(of directory: URL, history: [String: URL]) -> ProjectMarkers {
        let fileManager = FileManager.default
        func exists(_ name: String) -> Bool {
            fileManager.fileExists(atPath: directory.appendingPathComponent(name).path)
        }
        var markers: ProjectMarkers = []
        if exists("CLAUDE.md") || exists(".claude/CLAUDE.md") { markers.insert(.claudeMD) }
        if exists(".claude") { markers.insert(.claudeSettings) }
        if history[claudeKey(directory)] != nil { markers.insert(.claudeHistory) }
        if agentFiles.contains(where: exists) || agentFolders.contains(where: exists) { markers.insert(.otherAgents) }
        if exists(".ashterm/room.json") { markers.insert(.room) }
        if exists(".git") { markers.insert(.git) }
        if manifests.contains(where: exists) { markers.insert(.manifest) }
        if !markers.contains(.manifest),
           let names = try? fileManager.contentsOfDirectory(atPath: directory.path),
           names.contains(where: { manifestExtensions.contains(($0 as NSString).pathExtension) }) {
            markers.insert(.manifest)
        }
        return markers
    }

    /// The single visible entry of `directory` when that entry is a folder.
    private static func onlySubfolder(of directory: URL) -> URL? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter({ !$0.hasPrefix(".") }), names.count == 1
        else { return nil }
        return subdirectories(of: directory).first
    }

    /// Claude Code names transcript folders after the real working directory, with symlinks
    /// resolved (`/var/…` is `/private/var/…`), so compare the same way.
    private static func claudeKey(_ directory: URL) -> String {
        ClaudeCode.projectFolderName(for: directory.resolvingSymlinksInPath().path)
    }

    private static func subdirectories(of directory: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )) ?? []
        return contents.filter { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true, values.isSymbolicLink != true, values.isPackage != true
            else { return false }
            return !skipped.contains(url.lastPathComponent)
        }
    }

    /// Folder names under `~/.claude/projects` (encoded project paths) → their URLs.
    private static func claudeHistory(_ directory: URL?) -> [String: URL] {
        guard let directory,
              let folders = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return [:] }
        return Dictionary(folders.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func latestTranscriptDate(_ folder: URL) -> Date? {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return files.filter { $0.pathExtension == "jsonl" }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max()
    }
}
