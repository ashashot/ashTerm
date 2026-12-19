import Foundation
import Network

/// One HTTP/1.1 request, read whole: the remote API sends small JSON bodies only.
public struct HTTPRequest: Sendable, Equatable {
    public let method: String
    /// The path without the query, e.g. `/api/chat`.
    public let path: String
    public let query: [String: String]
    /// Header names in lower case.
    public let headers: [String: String]
    public let body: Data
    /// The peer's address, for logs and lockouts.
    public var remote: String = ""

    public init(method: String, path: String, query: [String: String] = [:], headers: [String: String] = [:],
                body: Data = Data()) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
    }

    public static let maxHeaderBytes = 16 * 1024
    public static let maxBodyBytes = 1024 * 1024

    public enum ParseResult: Equatable {
        /// More bytes are needed.
        case incomplete
        case invalid
        case complete(HTTPRequest)
    }

    /// Parses `buffer` once it holds a whole request.
    public static func parse(_ buffer: Data, maxBodyBytes: Int = maxBodyBytes) -> ParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let end = buffer.range(of: separator) else {
            return buffer.count > maxHeaderBytes ? .invalid : .incomplete
        }
        guard let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        let lines = head.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0, length <= maxBodyBytes else { return .invalid }
        let bodyStart = end.upperBound
        guard buffer.endIndex - bodyStart >= length else { return .incomplete }
        let body = Data(buffer[bodyStart..<(bodyStart + length)])

        let target = String(start[1])
        let components = URLComponents(string: target)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return .complete(HTTPRequest(method: String(start[0]), path: components?.path ?? target, query: query,
                                     headers: headers, body: body))
    }

    /// Decodes the JSON body.
    public func decode<T: Decodable>(_ type: T.Type) -> T? {
        try? JSONDecoder().decode(type, from: body)
    }
}

public struct HTTPResponse: Sendable {
    public var status: Int
    public var contentType: String
    public var body: Data
    public var headers: [String: String]

    public init(status: Int = 200, contentType: String = "text/plain; charset=utf-8", body: Data = Data(),
                headers: [String: String] = [:]) {
        self.status = status
        self.contentType = contentType
        self.body = body
        self.headers = headers
    }

    public static func json<T: Encodable>(_ value: T, status: Int = 200) -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = (try? encoder.encode(value)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, contentType: "application/json; charset=utf-8", body: body)
    }

    public static func error(_ status: Int, _ message: String) -> HTTPResponse {
        json(["error": message], status: status)
    }

    public static func text(_ text: String, type: String = "text/plain; charset=utf-8") -> HTTPResponse {
        HTTPResponse(contentType: type, body: Data(text.utf8))
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 409: "Conflict"
        case 413: "Payload Too Large"
        case 429: "Too Many Requests"
        default: "Error"
        }
    }

    /// The bytes on the wire. Every connection carries one request: `Connection: close`.
    public var serialized: Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        var all = headers
        all["Content-Type"] = contentType
        all["Content-Length"] = String(body.count)
        all["Connection"] = "close"
        all["Cache-Control"] = all["Cache-Control"] ?? "no-store"
        all["X-Content-Type-Options"] = "nosniff"
        for (name, value) in all.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }
}

/// A small HTTP server for the phone remote: listens on every interface, advertises itself over
/// Bonjour and hands each request to `handler` on the main actor.
public final class HTTPServer: @unchecked Sendable {
    public typealias Handler = @MainActor @Sendable (HTTPRequest) async -> HTTPResponse

    public enum State: Equatable, Sendable {
        case stopped
        case starting
        case ready(port: UInt16)
        case failed(String)
    }

    private let handler: Handler
    private let queue = DispatchQueue(label: "ashTerm remote server")
    private var listener: NWListener?
    /// Called on the main actor when the listener changes state.
    public var onStateChange: (@MainActor @Sendable (State) -> Void)?

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// Starts listening on `port`; `serviceName` is the Bonjour name (`_ashterm._tcp`).
    public func start(port: UInt16, serviceName: String) throws {
        stop()
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw ControlError("invalid port \(port)") }
        let listener = try NWListener(using: parameters, on: nwPort)
        listener.service = NWListener.Service(name: serviceName, type: "_ashterm._tcp")
        listener.stateUpdateHandler = { [weak self] state in
            let mapped: State = switch state {
            case .ready: .ready(port: listener.port?.rawValue ?? port)
            case .failed(let error): .failed(error.localizedDescription)
            case .cancelled: .stopped
            default: .starting
            }
            if case .failed = mapped { listener.cancel() }
            guard let callback = self?.onStateChange else { return }
            Task { @MainActor in callback(mapped) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        let remote: String = switch connection.endpoint {
        case .hostPort(let host, _): "\(host)"
        default: "\(connection.endpoint)"
        }
        receive(on: connection, buffer: Data(), remote: remote)
        // A client that never finishes its request does not hold the connection forever.
        queue.asyncAfter(deadline: .now() + 30) { connection.cancel() }
    }

    private func receive(on connection: NWConnection, buffer: Data, remote: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch HTTPRequest.parse(buffer) {
            case .complete(var request):
                request.remote = remote
                let handler = self.handler
                Task {
                    let response = await handler(request)
                    connection.send(content: response.serialized, completion: .contentProcessed { _ in connection.cancel() })
                }
            case .invalid:
                connection.send(content: HTTPResponse.error(400, "bad request").serialized,
                                completion: .contentProcessed { _ in connection.cancel() })
            case .incomplete:
                if error != nil || isComplete { connection.cancel(); return }
                self.receive(on: connection, buffer: buffer, remote: remote)
            }
        }
    }
}
