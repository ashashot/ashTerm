import Foundation
import Network

/// Lightweight local HTTP server exposing `LocalModelService` (Uzu) via
/// Anthropic Messages (`/v1/messages`), OpenAI Chat Completions (`/v1/chat/completions`),
/// and model discovery (`/v1/models`, `/api/tags`) endpoints on `127.0.0.1`.
public actor LocalModelServer {
    public static let defaultPort: UInt16 = 11435

    public let service: LocalModelService
    private var listener: NWListener?
    private var activePort: UInt16 = LocalModelServer.defaultPort

    public var isRunning: Bool { listener != nil }
    public var baseURL: String { "http://127.0.0.1:\(activePort)" }

    public init(service: LocalModelService = LocalModelService()) {
        self.service = service
    }

    /// Starts listening on `127.0.0.1:<port>`. Calling when already running is a no-op.
    public func start(port: UInt16 = LocalModelServer.defaultPort) async throws {
        if listener != nil { return }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Without this the listener accepts connections from the whole network.
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        let newListener = try NWListener(using: parameters)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let stateBox = StartupState()
            newListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if stateBox.completeOnce() {
                        continuation.resume()
                    }
                case .failed(let error):
                    if stateBox.completeOnce() {
                        continuation.resume(throwing: error)
                    }
                case .cancelled:
                    if stateBox.completeOnce() {
                        continuation.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                guard let self else {
                    connection.cancel()
                    return
                }
                self.handleConnection(connection)
            }
            newListener.start(queue: DispatchQueue(label: "com.mbx.ashterm.uzu-http-server"))
        }

        self.listener = newListener
        self.activePort = newListener.port?.rawValue ?? port
    }

    /// Stops the HTTP server.
    public func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - Connection handling

    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue(label: "com.mbx.ashterm.uzu-http-conn"))
        Task {
            defer { connection.cancel() }
            do {
                guard let request = try await Self.readHTTPRequest(from: connection) else {
                    try await Self.sendJSON(["error": ["message": "Malformed or too large request"]],
                                            status: "400 Bad Request", on: connection)
                    return
                }
                guard Self.isLocal(request) else {
                    try await Self.sendJSON(["error": ["message": "Requests from web pages are not allowed"]],
                                            status: "403 Forbidden", on: connection)
                    return
                }
                await self.route(request: request, on: connection)
            } catch {
                return // The client is gone.
            }
        }
    }

    private func route(request: HTTPRequest, on connection: NWConnection) async {
        do {
            switch (request.method, request.path) {
            case ("GET", "/v1/models"):
                let ids = try await listModelsForAPI()
                let payload: [String: Any] = [
                    "object": "list",
                    "data": ids.map { ["id": $0, "object": "model", "owned_by": "uzu"] },
                ]
                try await Self.sendJSON(payload, status: "200 OK", on: connection)

            case ("GET", "/api/tags"):
                let ids = try await listModelsForAPI()
                let payload: [String: Any] = [
                    "models": ids.map { ["name": $0, "model": $0] },
                ]
                try await Self.sendJSON(payload, status: "200 OK", on: connection)

            case ("POST", "/v1/messages/count_tokens"):
                let tokens = Self.estimateTokens(from: request.body)
                try await Self.sendJSON(["input_tokens": tokens], status: "200 OK", on: connection)

            case ("POST", "/v1/messages"):
                try await handleAnthropicMessages(body: request.body, on: connection)

            case ("POST", "/v1/chat/completions"):
                try await handleOpenAIChatCompletions(body: request.body, on: connection)

            default:
                try await Self.sendJSON(
                    ["error": ["message": "Not found: \(request.method) \(request.path)"]],
                    status: "404 Not Found",
                    on: connection
                )
            }
        } catch {
            try? await Self.sendJSON(
                ["error": ["message": error.localizedDescription]],
                status: "500 Internal Server Error",
                on: connection
            )
        }
    }

    private func listModelsForAPI() async throws -> [String] {
        let onDevice = try await service.onDeviceModelIdentifiers()
        if !onDevice.isEmpty {
            return onDevice
        }
        return try await service.chatModelIdentifiers()
    }

    // MARK: - Anthropic Messages API (/v1/messages)

    private func handleAnthropicMessages(body: Data, on connection: NWConnection) async throws {
        guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            try await Self.sendJSON(["error": ["message": "Invalid JSON body"]], status: "400 Bad Request", on: connection)
            return
        }

        let modelId = (json["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let maxTokens = (json["max_tokens"] as? NSNumber)?.uint32Value
        let stream = (json["stream"] as? Bool) ?? false

        var chatMessages: [LocalChatMessage] = []
        if let systemText = Self.extractTextContent(json["system"]), !systemText.isEmpty {
            chatMessages.append(LocalChatMessage(role: .system, content: systemText))
        }
        if let rawMessages = json["messages"] as? [[String: Any]] {
            for item in rawMessages {
                let roleStr = (item["role"] as? String) ?? "user"
                let role: LocalChatMessage.Role = roleStr == "assistant" ? .assistant : .user
                if let text = Self.extractTextContent(item["content"]), !text.isEmpty {
                    chatMessages.append(LocalChatMessage(role: role, content: text))
                }
            }
        }

        try await ensureModelDownloaded(identifier: modelId)

        let messageId = "msg_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24))"
        let inputTokens = Self.estimateTokens(from: body)

        if stream {
            try await Self.sendSSEHeaders(on: connection)
            try await Self.sendSSE(
                event: "message_start",
                data: [
                    "type": "message_start",
                    "message": [
                        "id": messageId,
                        "type": "message",
                        "role": "assistant",
                        "model": modelId,
                        "content": [],
                        "stop_reason": NSNull(),
                        "usage": ["input_tokens": inputTokens, "output_tokens": 0],
                    ],
                ],
                on: connection
            )
            try await Self.sendSSE(
                event: "content_block_start",
                data: [
                    "type": "content_block_start",
                    "index": 0,
                    "content_block": ["type": "text", "text": ""],
                ],
                on: connection
            )

            var previousText = ""
            var outputTokens: UInt64 = 0
            for try await chunk in service.streamReply(modelIdentifier: modelId, messages: chatMessages, tokenLimit: maxTokens) {
                outputTokens = chunk.outputTokens
                let delta = Self.textDelta(from: previousText, to: chunk.text)
                if !delta.isEmpty {
                    previousText = chunk.text
                    try await Self.sendSSE(
                        event: "content_block_delta",
                        data: [
                            "type": "content_block_delta",
                            "index": 0,
                            "delta": ["type": "text_delta", "text": delta],
                        ],
                        on: connection
                    )
                }
            }

            try await Self.sendSSE(
                event: "content_block_stop",
                data: ["type": "content_block_stop", "index": 0],
                on: connection
            )
            try await Self.sendSSE(
                event: "message_delta",
                data: [
                    "type": "message_delta",
                    "delta": ["stop_reason": "end_turn", "stop_sequence": NSNull()],
                    "usage": ["output_tokens": outputTokens],
                ],
                on: connection
            )
            try await Self.sendSSE(
                event: "message_stop",
                data: ["type": "message_stop"],
                on: connection
            )
        } else {
            let result = try await service.reply(modelIdentifier: modelId, messages: chatMessages, tokenLimit: maxTokens)
            let response: [String: Any] = [
                "id": messageId,
                "type": "message",
                "role": "assistant",
                "model": modelId,
                "content": [["type": "text", "text": result.text]],
                "stop_reason": "end_turn",
                "stop_sequence": NSNull(),
                "usage": [
                    "input_tokens": inputTokens,
                    "output_tokens": result.outputTokens,
                ],
            ]
            try await Self.sendJSON(response, status: "200 OK", on: connection)
        }
    }

    // MARK: - OpenAI Chat Completions API (/v1/chat/completions)

    private func handleOpenAIChatCompletions(body: Data, on connection: NWConnection) async throws {
        guard let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            try await Self.sendJSON(["error": ["message": "Invalid JSON body"]], status: "400 Bad Request", on: connection)
            return
        }

        let modelId = (json["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let maxTokens = (json["max_tokens"] as? NSNumber)?.uint32Value
        let stream = (json["stream"] as? Bool) ?? false

        var chatMessages: [LocalChatMessage] = []
        if let rawMessages = json["messages"] as? [[String: Any]] {
            for item in rawMessages {
                let roleStr = (item["role"] as? String) ?? "user"
                let role: LocalChatMessage.Role = switch roleStr {
                case "system", "developer": .system
                case "assistant": .assistant
                default: .user
                }
                if let text = Self.extractTextContent(item["content"]), !text.isEmpty {
                    chatMessages.append(LocalChatMessage(role: role, content: text))
                }
            }
        }

        try await ensureModelDownloaded(identifier: modelId)

        let completionId = "chatcmpl-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24))"
        let created = Int(Date().timeIntervalSince1970)

        if stream {
            try await Self.sendSSEHeaders(on: connection)
            var previousText = ""
            for try await chunk in service.streamReply(modelIdentifier: modelId, messages: chatMessages, tokenLimit: maxTokens) {
                let delta = Self.textDelta(from: previousText, to: chunk.text)
                if !delta.isEmpty {
                    previousText = chunk.text
                    try await Self.sendSSE(
                        event: nil,
                        data: [
                            "id": completionId,
                            "object": "chat.completion.chunk",
                            "created": created,
                            "model": modelId,
                            "choices": [
                                [
                                    "index": 0,
                                    "delta": ["content": delta],
                                    "finish_reason": NSNull(),
                                ]
                            ],
                        ],
                        on: connection
                    )
                }
            }
            try await Self.sendSSE(
                event: nil,
                data: [
                    "id": completionId,
                    "object": "chat.completion.chunk",
                    "created": created,
                    "model": modelId,
                    "choices": [
                        [
                            "index": 0,
                            "delta": [String: Any](),
                            "finish_reason": "stop",
                        ]
                    ],
                ],
                on: connection
            )
            try await Self.sendRaw("data: [DONE]\n\n", on: connection)
        } else {
            let result = try await service.reply(modelIdentifier: modelId, messages: chatMessages, tokenLimit: maxTokens)
            let inputTokens = Self.estimateTokens(from: body)
            let response: [String: Any] = [
                "id": completionId,
                "object": "chat.completion",
                "created": created,
                "model": modelId,
                "choices": [
                    [
                        "index": 0,
                        "message": ["role": "assistant", "content": result.text],
                        "finish_reason": "stop",
                    ]
                ],
                "usage": [
                    "prompt_tokens": inputTokens,
                    "completion_tokens": result.outputTokens,
                    "total_tokens": inputTokens + Int(result.outputTokens),
                ],
            ]
            try await Self.sendJSON(response, status: "200 OK", on: connection)
        }
    }

    private func ensureModelDownloaded(identifier: String) async throws {
        guard !identifier.isEmpty else {
            throw LocalModelError.modelNotFound("<empty>")
        }
        if identifier.hasPrefix("/") || identifier.hasPrefix("~") {
            return
        }
        let onDevice = try await service.onDeviceModelIdentifiers()
        if !onDevice.contains(identifier) {
            try await service.downloadModel(identifier: identifier)
        }
    }

    // MARK: - Helpers

    private static func textDelta(from previous: String, to current: String) -> String {
        if current.hasPrefix(previous) {
            return String(current.dropFirst(previous.count))
        }
        return current
    }

    private static func extractTextContent(_ raw: Any?) -> String? {
        if let string = raw as? String {
            return string
        }
        if let blocks = raw as? [[String: Any]] {
            let texts = blocks.compactMap { block -> String? in
                if let text = block["text"] as? String {
                    return text
                }
                if let content = block["content"] as? String {
                    return content
                }
                return nil
            }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")
        }
        return nil
    }

    private static func estimateTokens(from data: Data) -> Int {
        max(1, data.count / 4)
    }

    // MARK: - Minimal HTTP/1.1 & SSE transport

    /// Conversations are resent whole with every request, so the limit is far above the phone remote's.
    static let maxBodyBytes = 32 * 1024 * 1024

    /// Reads one request; nil when it is malformed or too large.
    private static func readHTTPRequest(from connection: NWConnection) async throws -> HTTPRequest? {
        var buffer = Data()
        while true {
            switch HTTPRequest.parse(buffer, maxBodyBytes: maxBodyBytes) {
            case .complete(let request): return request
            case .invalid: return nil
            case .incomplete:
                let chunk = try await receiveChunk(from: connection)
                if chunk.isEmpty { throw URLError(.networkConnectionLost) }
                buffer.append(chunk)
            }
        }
    }

    /// The server has no login, so web pages must not reach it: a browser names the page's site in
    /// `Origin`, and a site whose name was pointed at 127.0.0.1 (DNS rebinding) shows up in `Host`.
    static func isLocal(_ request: HTTPRequest) -> Bool {
        func isLoopback(_ url: String) -> Bool {
            ["localhost", "127.0.0.1", "[::1]", "::1"].contains(URLComponents(string: url)?.host?.lowercased() ?? "")
        }
        if let origin = request.headers["origin"], !isLoopback(origin) { return false }
        if let host = request.headers["host"], !isLoopback("http://" + host) { return false }
        return true
    }

    private static func receiveChunk(from connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: Data())
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    private static func sendJSON(_ object: Any, status: String, on connection: NWConnection) async throws {
        let body = try JSONSerialization.data(withJSONObject: object)
        let header =
            "HTTP/1.1 \(status)\r\n" +
            "Content-Type: application/json\r\n" +
            "Content-Length: \(body.count)\r\n" +
            "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        try await sendData(payload, on: connection)
    }

    private static func sendSSEHeaders(on connection: NWConnection) async throws {
        let header =
            "HTTP/1.1 200 OK\r\n" +
            "Content-Type: text/event-stream\r\n" +
            "Cache-Control: no-cache\r\n" +
            "Connection: keep-alive\r\n\r\n"
        try await sendRaw(header, on: connection)
    }

    private static func sendSSE(event: String?, data: Any, on connection: NWConnection) async throws {
        let json = try JSONSerialization.data(withJSONObject: data)
        let jsonString = String(decoding: json, as: UTF8.self)
        var frame = ""
        if let event {
            frame += "event: \(event)\n"
        }
        frame += "data: \(jsonString)\n\n"
        try await sendRaw(frame, on: connection)
    }

    private static func sendRaw(_ string: String, on connection: NWConnection) async throws {
        try await sendData(Data(string.utf8), on: connection)
    }

    private static func sendData(_ data: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }
}

private final class StartupState: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    func completeOnce() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if completed { return false }
        completed = true
        return true
    }
}
