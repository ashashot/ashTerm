import Foundation
import Uzu

/// Errors produced when loading or running a local Uzu model.
public enum LocalModelError: Error, LocalizedError, Sendable, Equatable {
    case modelNotFound(String)
    case emptyResponse
    case generationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotFound(let identifier):
            return "Local model '\(identifier)' was not found in Uzu registry."
        case .emptyResponse:
            return "The local model returned an empty response."
        case .generationFailed(let reason):
            return "Local model generation failed: \(reason)"
        }
    }
}

/// A role-tagged chat message for local inference.
public struct LocalChatMessage: Sendable, Equatable {
    public enum Role: Sendable, Equatable {
        case system
        case user
        case assistant
    }

    public var role: Role
    public var content: String

    public init(role: Role, content: String) {
        self.role = role
        self.content = content
    }
}

/// Output produced by a local Uzu model.
public struct LocalReply: Sendable, Equatable {
    public var text: String
    public var reasoning: String?
    public var outputTokens: UInt64

    public init(text: String, reasoning: String? = nil, outputTokens: UInt64 = 0) {
        self.text = text
        self.reasoning = reasoning
        self.outputTokens = outputTokens
    }
}

/// Actor managing the local Uzu inference engine, model downloads, and chat sessions.
public actor LocalModelService {
    private var engine: Engine?

    public init() {}

    /// Ensures the Uzu engine is initialized and returns it.
    private func ensureEngine() async throws -> Engine {
        if let engine {
            return engine
        }
        let created = try await Engine.create(config: EngineConfig.create())
        self.engine = created
        return created
    }

    /// Resolves a model by filesystem path (if it starts with `/` or `~`) or by Uzu identifier.
    private func resolveModel(identifier: String) async throws -> (Engine, Model) {
        let engine = try await ensureEngine()
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            if let model = try await engine.modelByPath(path: expanded) {
                return (engine, model)
            }
            throw LocalModelError.modelNotFound(trimmed)
        }
        guard let model = try await engine.model(identifier: trimmed) else {
            throw LocalModelError.modelNotFound(trimmed)
        }
        return (engine, model)
    }

    /// Returns identifiers of models already downloaded on this device.
    public func onDeviceModelIdentifiers() async throws -> [String] {
        let engine = try await ensureEngine()
        return try await engine.modelsOnDevice().map(\.identifier).sorted()
    }

    /// Returns identifiers of chat models available in Uzu (on-device and downloadable).
    public func chatModelIdentifiers() async throws -> [String] {
        let engine = try await ensureEngine()
        return try await engine.modelsForChat().map(\.identifier).sorted()
    }

    /// Downloads the specified model if needed, reporting progress in `0.0...1.0`.
    public func downloadModel(
        identifier: String,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let (engine, model) = try await resolveModel(identifier: identifier)
        for try await update in try await engine.download(model: model).iterator() {
            onProgress?(Double(update.progress()))
        }
    }

    /// Generates a single complete reply for the given conversation messages.
    public func reply(
        modelIdentifier: String,
        messages: [LocalChatMessage],
        tokenLimit: UInt32? = nil
    ) async throws -> LocalReply {
        let (engine, model) = try await resolveModel(identifier: modelIdentifier)
        let session = try await engine.chat(model: model, config: .create())
        let input = Self.mapMessages(messages)
        let config = Self.replyConfig(tokenLimit: tokenLimit)

        let replies = try await session.reply(input: input, config: config)
        guard let last = replies.last else {
            throw LocalModelError.emptyResponse
        }

        let text = (last.message.text() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let reasoning = last.message.reasoning()?.trimmingCharacters(in: .whitespacesAndNewlines)
        return LocalReply(
            text: text,
            reasoning: reasoning,
            outputTokens: UInt64(last.stats.tokensCountOutput ?? 0)
        )
    }

    /// Streams incremental reply updates for the given conversation messages.
    public nonisolated func streamReply(
        modelIdentifier: String,
        messages: [LocalChatMessage],
        tokenLimit: UInt32? = nil
    ) -> AsyncThrowingStream<LocalReply, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (engine, model) = try await self.resolveModel(identifier: modelIdentifier)
                    let session = try await engine.chat(model: model, config: .create())
                    let input = Self.mapMessages(messages)
                    let config = Self.replyConfig(tokenLimit: tokenLimit)

                    let stream = await session.replyWithStream(input: input, config: config)
                    for try await update in stream.iterator() {
                        if Task.isCancelled {
                            stream.cancelToken().cancel()
                            break
                        }
                        switch update {
                        case .replies(let replies):
                            if let last = replies.last {
                                let text = (last.message.text() ?? "")
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                let reasoning = last.message.reasoning()?
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                continuation.yield(
                                    LocalReply(
                                        text: text,
                                        reasoning: reasoning,
                                        outputTokens: UInt64(last.stats.tokensCountOutput ?? 0)
                                    )
                                )
                            }
                        case .error(let error):
                            stream.cancelToken().cancel()
                            throw error
                        case .toolResults:
                            break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private static func mapMessages(_ messages: [LocalChatMessage]) -> [Uzu.ChatMessage] {
        messages.map { message in
            let role: Uzu.ChatRole = switch message.role {
            case .system: .system
            case .user: .user
            case .assistant: .assistant
            }
            return Uzu.ChatMessage.forRole(role: role).withText(text: message.content)
        }
    }

    private static func replyConfig(tokenLimit: UInt32?) -> ChatReplyConfig {
        let base = ChatReplyConfig.create()
        if let tokenLimit {
            return base.withTokenLimit(tokenLimit: tokenLimit)
        }
        return base
    }
}
