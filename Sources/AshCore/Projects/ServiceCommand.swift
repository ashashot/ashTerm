import Darwin
import Foundation

/// `ashterm services …`: how agents keep a project's list of local services up to date.
/// It only edits the list; services are started by the user.
public enum ServiceCommand: Equatable, Sendable {
    case list
    case add(name: String, command: String, folder: String, port: Int?)
    case remove(name: String)

    public static let usage = """
    usage: ashterm services
           ashterm services add NAME "COMMAND" [--folder PATH] [--port N]
           ashterm services remove NAME
    """

    public struct Failure: LocalizedError, Equatable {
        public let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    public init(arguments: [String]) throws {
        var words: [String] = []
        var folder = "", port: Int?
        var rest = arguments[...]
        while let word = rest.popFirst() {
            guard word == "--folder" || word == "--port" else { words.append(word); continue }
            guard let value = rest.popFirst() else { throw Failure("\(word) needs a value\n\(Self.usage)") }
            if word == "--folder" {
                folder = value
            } else {
                guard let number = Int(value) else { throw Failure("“\(value)” is not a port") }
                port = number
            }
        }
        switch (words.first, words.count) {
        case (nil, _): self = .list
        case ("add", 3): self = .add(name: words[1], command: words[2], folder: folder, port: port)
        case ("add", 4...): throw Failure("put the command in quotes\n\(Self.usage)")
        case ("remove", 2): self = .remove(name: words[1])
        default: throw Failure(Self.usage)
        }
    }

    /// Does what the command says in `project` and returns the text to print.
    public func run(project: String) throws -> String {
        switch self {
        case .list:
            let services = try ProjectServiceStore.load(project: project)
            guard !services.isEmpty else { return "no services" }
            return services.map(Self.line).joined(separator: "\n")
        case .add(let name, let command, let folder, let port):
            return try ProjectServiceStore.locked(project: project) {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                let known = try ProjectServiceStore.load(project: project).first { Self.same($0.name, name) }
                var service = ProjectService(name: name, command: command, folder: folder, port: port)
                if let known { service.id = known.id }
                try ProjectServiceStore.save(service, project: project)
                return (known == nil ? "added " : "updated ") + Self.line(try service.validated(in: project))
            }
        case .remove(let name):
            return try ProjectServiceStore.locked(project: project) {
                guard let service = try ProjectServiceStore.load(project: project).first(where: { Self.same($0.name, name) }) else {
                    throw Failure("no service named “\(name)”")
                }
                try ProjectServiceStore.remove(id: service.id, project: project)
                return "removed " + service.name
            }
        }
    }

    /// The project a folder belongs to: the one an agent's worktree is in, the nearest folder
    /// above with `.ashterm`, the root of the repository, or the folder itself.
    public static func project(containing directory: String, home: String = NSHomeDirectory()) -> String {
        let path = URL(fileURLWithPath: directory).standardizedFileURL.path
        if let range = path.range(of: "/.worktrees/") { return String(path[..<range.lowerBound]) }
        for marker in [RoomStore.directoryName, ".git"] {
            var folder = URL(fileURLWithPath: path)
            while folder.path != "/", folder.path != home {
                if FileManager.default.fileExists(atPath: folder.appendingPathComponent(marker).path) { return folder.path }
                folder.deleteLastPathComponent()
            }
        }
        return path
    }

    private static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    private static func line(_ service: ProjectService) -> String {
        var text = "\(service.name): \(service.command)"
        if !service.folder.isEmpty { text += "  in \(service.folder)" }
        if let port = service.port { text += "  port \(port)" }
        return text
    }
}

extension ProjectServiceStore {
    /// Keeps two agents that register services at the same time from losing one of them.
    static func locked<Result>(project: String, _ body: () throws -> Result) throws -> Result {
        let directory = RoomStore.directory(for: project)
        try ProjectAvailability.createMetadataDirectory(directory, project: project)
        let handle = open(directory.path, O_RDONLY)
        guard handle >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(handle) }
        guard flock(handle, LOCK_EX) == 0 else { throw CocoaError(.fileLocking) }
        return try body()
    }
}
