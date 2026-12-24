import Darwin
import Foundation

/// Something the project needs running to work locally: a dev server, an API, a database.
/// Kept in `.ashterm/services.json`; nothing in it runs until the user starts it.
public struct ProjectService: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Typed into a shell as is. It has to stay in the foreground, so its end is seen.
    public var command: String
    /// Folder the command runs in, relative to the project; empty for the project itself.
    public var folder: String
    /// Port the service answers on when it is ready; `nil` when it has none or it is not known.
    public var port: Int?

    public init(id: String = UUID().uuidString.lowercased(), name: String, command: String, folder: String = "", port: Int? = nil) {
        self.id = id
        self.name = name
        self.command = command
        self.folder = folder
        self.port = port
    }

    public enum Invalid: LocalizedError, Equatable {
        case name
        case command
        case folder(String)
        case port

        public var errorDescription: String? {
            switch self {
            case .name: "Enter a name."
            case .command: "Enter a command on one line."
            case .folder(let folder): "The folder “\(folder)” is not in the project."
            case .port: "Enter a port from 1 to 65535."
            }
        }
    }

    /// The service with its fields trimmed, or the reason it cannot be saved.
    public func validated(in project: String) throws -> ProjectService {
        var result = self
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        result.folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.name.isEmpty else { throw Invalid.name }
        // A second line would be typed into the running service.
        guard !result.command.isEmpty, !result.command.contains(where: \.isNewline) else { throw Invalid.command }
        if let port, !(1...65535).contains(port) { throw Invalid.port }
        _ = try result.directory(in: project)
        return result
    }

    /// The existing folder to run in. A path or a link that leads out of the project is refused.
    public func directory(in project: String) throws -> String {
        let root = URL(fileURLWithPath: project).resolvingSymlinksInPath().standardizedFileURL.path
        let path = URL(fileURLWithPath: project).appendingPathComponent(folder).resolvingSymlinksInPath().standardizedFileURL.path
        var isDirectory: ObjCBool = false
        guard path == root || path.hasPrefix(root + "/"),
              FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw Invalid.folder(folder) }
        return path
    }
}

/// Reads and writes a project's services.
public enum ProjectServiceStore {
    public static func url(for project: String) -> URL {
        RoomStore.directory(for: project).appendingPathComponent("services.json")
    }

    /// A missing file means no services; a damaged one throws, so that it is not overwritten.
    public static func load(project: String) throws -> [ProjectService] {
        let data: Data
        do {
            data = try Data(contentsOf: url(for: project))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return try JSONDecoder().decode([ProjectService].self, from: data)
    }

    /// Adds the service, or replaces the one with its ID.
    public static func save(_ service: ProjectService, project: String) throws {
        let service = try service.validated(in: project)
        var services = try load(project: project)
        if let index = services.firstIndex(where: { $0.id == service.id }) {
            services[index] = service
        } else {
            services.append(service)
        }
        try write(services, project: project)
    }

    public static func remove(id: String, project: String) throws {
        try write(load(project: project).filter { $0.id != id }, project: project)
    }

    private static func write(_ services: [ProjectService], project: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try ProjectAvailability.createMetadataDirectory(RoomStore.directory(for: project), project: project)
        try encoder.encode(services).write(to: url(for: project), options: .atomic)
        RoomStore.ignoreInGit(project)
    }
}

/// One start of a service, from the click to its end.
public struct ServiceRun: Sendable, Equatable {
    /// How long a service may take to open its port before that is worth a warning.
    public static let startupTime: TimeInterval = 60

    public enum State: Sendable, Equatable {
        case stopped
        case starting
        case running
        /// The process lives, but nothing answers on its port.
        case notResponding
        case stopping
        /// Ended by itself without an error.
        case finished
        /// Ended with an error; `nil` when the shell does not report exit codes.
        case failed(Int?)

        /// There is something to stop.
        public var isLive: Bool {
            switch self {
            case .starting, .running, .notResponding, .stopping: true
            case .stopped, .finished, .failed: false
            }
        }
    }

    public let startedAt: Date
    public private(set) var hasLaunched = false
    public private(set) var isStopping = false
    private var hasAnswered = false
    private var end: State?

    public init(startedAt: Date = Date()) {
        self.startedAt = startedAt
    }

    public mutating func launched() { hasLaunched = true }

    /// The user asked for the end, so whatever exit code follows is not a failure.
    public mutating func requestStop() {
        if end == nil { isStopping = true }
    }

    /// Records the end once. Returns whether it was an unexpected failure.
    @discardableResult
    public mutating func ended(exitCode: Int?) -> Bool {
        guard end == nil else { return false }
        if isStopping {
            end = .stopped
        } else {
            switch exitCode {
            case 0: end = .finished
            // Ctrl-C or a request to quit from the service's own terminal.
            case 130, 143: end = .stopped
            default: end = .failed(exitCode)
            }
        }
        isStopping = false
        if case .failed = end { return true }
        return false
    }

    /// - Parameter portAnswers: `nil` when the service has no port to check.
    public mutating func state(portAnswers: Bool?, at now: Date) -> State {
        if let end { return end }
        if isStopping { return .stopping }
        guard hasLaunched else { return .starting }
        guard let portAnswers else { return .running }
        if portAnswers {
            hasAnswered = true
            return .running
        }
        return hasAnswered || now.timeIntervalSince(startedAt) > Self.startupTime ? .notResponding : .starting
    }
}

/// Whether anything on this Mac accepts connections on a port.
public enum PortProbe {
    public static func answers(_ port: Int) -> Bool {
        guard let port = UInt16(exactly: port), port > 0 else { return false }
        return connects(AF_INET, port) || connects(AF_INET6, port)
    }

    private static func connects(_ family: Int32, _ port: UInt16) -> Bool {
        let handle = socket(family, SOCK_STREAM, 0)
        guard handle >= 0 else { return false }
        defer { close(handle) }
        _ = fcntl(handle, F_SETFL, O_NONBLOCK)
        let result: Int32
        if family == AF_INET {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
            result = open(handle, &address)
        } else {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            address.sin6_addr = in6addr_loopback
            result = open(handle, &address)
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var descriptor = pollfd(fd: handle, events: Int16(POLLOUT), revents: 0)
        guard poll(&descriptor, 1, 300) == 1 else { return false }
        var error: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(handle, SOL_SOCKET, SO_ERROR, &error, &size) == 0 && error == 0
    }

    private static func open<Address>(_ handle: Int32, _ address: inout Address) -> Int32 {
        withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(handle, $0, socklen_t(MemoryLayout<Address>.size))
            }
        }
    }
}
