import Foundation

/// Messages between the `ashterm` CLI (running inside a session) and the app, one JSON line each.
public struct ControlRequest: Codable, Sendable, Equatable {
    public enum Command: String, Codable, Sendable {
        /// Notify the user and flag the session as waiting.
        case notify
        /// Give the session a name.
        case name
        /// Run a command in a new tab, or a new pane with `split`.
        case run
        /// Room agents: a message to another agent, the team, the mailbox, a vote for the lead,
        /// project status, rooms, project tasks and the project memory (`target`: the kind of a new
        /// entry; without it the shared entries are shown), and starting agents, for a lead the
        /// user allows to.
        case msg, team, inbox, vote, status, rooms, tasks, memory, launch
        case pause, resume
    }

    /// The caller's `ASHTERM_SID`.
    public let sessionID: String
    public let command: Command
    public let text: String
    public let directory: String?
    public var split = false
    /// The agent a message or a vote is for.
    public var target: String?

    public init(sessionID: String, command: Command, text: String, directory: String?, split: Bool = false,
                target: String? = nil) {
        self.target = target
        self.sessionID = sessionID
        self.command = command
        self.text = text
        self.directory = directory
        self.split = split
    }
}

public struct ControlResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let message: String?

    public init(ok: Bool, message: String? = nil) {
        self.ok = ok
        self.message = message
    }
}

public enum ControlSocket {
    /// `~/Library/Application Support/ashTerm/control.sock`; short enough for `sun_path` (104 bytes).
    public static var path: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ashTerm/control.sock").path
    }

    /// Sends one request and waits for the answer. Used by the CLI.
    public static func send(_ request: ControlRequest, to path: String = ControlSocket.path) throws -> ControlResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlError("cannot create socket") }
        defer { close(fd) }
        var address = try unixAddress(path)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { throw ControlError("ashTerm is not running or does not respond") }
        var line = try JSONEncoder().encode(request)
        line.append(UInt8(ascii: "\n"))
        try writeAll(fd, line)
        guard let answer = readLine(fd) else { throw ControlError("no answer from ashTerm") }
        return try JSONDecoder().decode(ControlResponse.self, from: answer)
    }

    static func unixAddress(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw ControlError("socket path too long") }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        return address
    }

    static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                guard written > 0 else { throw ControlError("write failed") }
                offset += written
            }
        }
    }

    /// Reads up to the first newline (or EOF), at most 64 KB.
    static func readLine(_ fd: Int32) -> Data? {
        var result = Data()
        var byte: UInt8 = 0
        while result.count < 65_536 {
            let count = read(fd, &byte, 1)
            guard count == 1 else { break }
            if byte == UInt8(ascii: "\n") { return result }
            result.append(byte)
        }
        return result.isEmpty ? nil : result
    }
}

public struct ControlError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Accepts CLI connections on the control socket and answers each with `handler`.
/// Runs its accept loop on a background thread; `handler` is called on the main actor.
public final class ControlServer: @unchecked Sendable {
    private let path: String
    private let handler: @MainActor @Sendable (ControlRequest) -> ControlResponse
    private var listener: Int32 = -1

    public init(path: String = ControlSocket.path, handler: @escaping @MainActor @Sendable (ControlRequest) -> ControlResponse) {
        self.path = path
        self.handler = handler
    }

    public func start() throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw ControlError("cannot create socket") }
        var address = try ControlSocket.unixAddress(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 8) == 0 else { throw ControlError("cannot listen on \(path)") }
        // Only this user may talk to the app.
        chmod(path, 0o600)

        let thread = Thread { [self] in acceptLoop() }
        thread.name = "ashTerm control socket"
        thread.start()
    }

    public func stop() {
        if listener >= 0 { close(listener) }
        listener = -1
        unlink(path)
    }

    private func acceptLoop() {
        while listener >= 0 {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { continue }
            Task { await serve(client) }
        }
    }

    private func serve(_ client: Int32) async {
        defer { close(client) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let response: ControlResponse
        if let line = ControlSocket.readLine(client),
           let request = try? JSONDecoder().decode(ControlRequest.self, from: line) {
            response = await handler(request)
        } else {
            response = ControlResponse(ok: false, message: "invalid request")
        }
        if var data = try? JSONEncoder().encode(response) {
            data.append(UInt8(ascii: "\n"))
            try? ControlSocket.writeAll(client, data)
        }
    }
}
