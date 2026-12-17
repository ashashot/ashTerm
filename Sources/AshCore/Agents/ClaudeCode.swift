import Foundation

/// What Claude Code publishes about a running instance in `~/.claude/sessions/<pid>.json`.
///
/// This file is an internal Claude Code format, not a documented API: every field is optional
/// and unknown values are passed through, so a format change degrades the display instead of
/// breaking it.
public struct ClaudeSessionInfo: Sendable, Equatable {
    public let pid: Int32
    public let sessionID: String
    public let workingDirectory: String?
    public let startedAt: Date?
    public let version: String?
    public let name: String?
    /// Raw status, e.g. `busy` or `idle`.
    public let status: String?
    public let statusUpdatedAt: Date?
}

public enum ClaudeCode {
    /// `CLAUDE_CONFIG_DIR` from the process environment if set, otherwise `~/.claude`.
    public static func configDirectory(environment: [String: String]?) -> URL {
        if let custom = environment?["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }

    public static func sessionInfo(pid: Int32, configDirectory: URL) -> ClaudeSessionInfo? {
        let url = configDirectory.appendingPathComponent("sessions/\(pid).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parseSessionInfo(data, pid: pid)
    }

    static func parseSessionInfo(_ data: Data, pid: Int32) -> ClaudeSessionInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessionID = object["sessionId"] as? String, !sessionID.isEmpty
        else { return nil }
        if let filePID = object["pid"] as? Int, filePID != Int(pid) { return nil }
        func date(_ key: String) -> Date? {
            (object[key] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        }
        return ClaudeSessionInfo(
            pid: pid,
            sessionID: sessionID,
            workingDirectory: object["cwd"] as? String,
            startedAt: date("startedAt"),
            version: object["version"] as? String,
            name: object["name"] as? String,
            status: object["status"] as? String,
            statusUpdatedAt: date("statusUpdatedAt")
        )
    }

    /// Transcripts live in `projects/<cwd with every non-alphanumeric character replaced by "-">/`.
    /// Falls back to searching all project folders, in case the encoding differs.
    public static func transcriptURL(for session: ClaudeSessionInfo, configDirectory: URL) -> URL? {
        let projects = configDirectory.appendingPathComponent("projects")
        let fileName = session.sessionID + ".jsonl"
        if let directory = session.workingDirectory {
            let candidate = projects.appendingPathComponent(projectFolderName(for: directory)).appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        let folders = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        return folders.lazy
            .map { $0.appendingPathComponent(fileName) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func projectFolderName(for directory: String) -> String {
        String(directory.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }
}

/// One tool call made by an agent: a shell command, a file read or edit, a web fetch…
public struct AgentAction: Sendable, Equatable, Identifiable {
    public let id: String
    /// Tool name as the agent reports it: `Bash`, `Read`, `Edit`, `WebFetch`, …
    public let tool: String
    /// The essential argument: the command, file path, URL or search pattern.
    public let summary: String
    /// The agent's own explanation, when it gives one (`description` of a Bash call).
    public let detail: String?
    public let startedAt: Date
    public var finishedAt: Date?
    public var failed: Bool?
    /// Beginning of the tool's output.
    public var outputPreview: String?

    public var duration: TimeInterval? { finishedAt.map { $0.timeIntervalSince(startedAt) } }
}

/// Running totals for one Claude Code transcript, built incrementally.
public struct ClaudeTranscriptSummary: Sendable, Equatable {
    public var usageByModel: [String: TokenUsage] = [:]
    /// Estimated cost at API prices; `nil` if a model in use has no known price.
    public var costUSD: Double? = 0
    /// Prompt size of the latest main-thread request: how full the context window is.
    public var contextTokens = 0
    public var contextWindow: Int?
    public var model: String?
    public var requestCount = 0
    /// Stop reason of the latest main-thread response (`end_turn`, `tool_use`, …).
    public var lastStopReason: String?
    public var lastActivity: Date?
    /// When the first request with a usage record was answered; `nil` if that line has no time.
    public var firstUsageAt: Date?
    /// Most recent tool calls, oldest first, at most `actionLimit`.
    public var actions: [AgentAction] = []
    /// Tool calls over the whole transcript, by tool name.
    public var toolCounts: [String: Int] = [:]
    public static let actionLimit = 100

    public init() {}

    public var usage: TokenUsage { usageByModel.values.reduce(TokenUsage(), +) }

    public var contextFraction: Double? {
        guard let contextWindow, contextWindow > 0 else { return nil }
        return min(Double(contextTokens) / Double(contextWindow), 1)
    }
}

/// Reads a Claude Code transcript (`.jsonl`) and keeps reading what gets appended.
///
/// A response is written as several lines sharing one `message.id`, each repeating the usage,
/// so usage is keyed by message ID: a repeat replaces the earlier value instead of adding to it.
public struct ClaudeTranscriptReader: Sendable {
    public let url: URL
    public private(set) var summary = ClaudeTranscriptSummary()

    private var offset: UInt64 = 0
    private var pending = Data()
    private var messages: [String: (model: String, usage: TokenUsage, fast: Bool)] = [:]
    private var unpricedModels: Set<String> = []
    private var cost: Double = 0

    public init(url: URL) {
        self.url = url
    }

    /// Reads new lines. Returns whether anything changed.
    @discardableResult
    public mutating func update() -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        if size < offset {
            // Rewritten or truncated: start over.
            self = ClaudeTranscriptReader(url: url)
        }
        guard size > offset else { return false }
        try? handle.seek(toOffset: offset)
        guard let chunk = try? handle.read(upToCount: Int(size - offset)), !chunk.isEmpty else { return false }
        offset += UInt64(chunk.count)
        ingest(chunk)
        return true
    }

    mutating func ingest(_ chunk: Data) {
        pending.append(chunk)
        guard let lastNewline = pending.lastIndex(of: UInt8(ascii: "\n")) else { return }
        let complete = pending[pending.startIndex...lastNewline]
        pending = Data(pending[pending.index(after: lastNewline)...])
        for line in complete.split(separator: UInt8(ascii: "\n")) {
            ingestLine(Data(line))
        }
        finish()
    }

    private static let usageMarker = Data("\"usage\"".utf8)
    private static let toolUseMarker = Data("\"tool_use\"".utf8)
    private static let toolResultMarker = Data("\"tool_result\"".utf8)
    private static let decoder = JSONDecoder()
    private static let timestampFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private mutating func ingestLine(_ line: Data) {
        if line.range(of: Self.toolUseMarker) != nil || line.range(of: Self.toolResultMarker) != nil {
            ingestTools(line)
        }
        // Most lines are tool results and file snapshots; skip them before paying for JSON.
        guard line.range(of: Self.usageMarker) != nil,
              let entry = try? Self.decoder.decode(TranscriptLine.self, from: line),
              entry.type == "assistant",
              let message = entry.message, let usage = message.usage, let model = message.model
        else { return }

        let tokens = TokenUsage(
            input: usage.input_tokens ?? 0,
            output: usage.output_tokens ?? 0,
            cacheRead: usage.cache_read_input_tokens ?? 0,
            cacheWrite5m: usage.cache_creation?.ephemeral_5m_input_tokens
                ?? (usage.cache_creation == nil ? usage.cache_creation_input_tokens ?? 0 : 0),
            cacheWrite1h: usage.cache_creation?.ephemeral_1h_input_tokens ?? 0
        )
        let fast = usage.speed == "fast"
        let id = message.id ?? UUID().uuidString
        let date = entry.timestamp.flatMap { try? Self.timestampFormat.parse($0) }
        // Only the very first one: a later time would make a resumed conversation look new.
        if messages.isEmpty { summary.firstUsageAt = date }

        if let previous = messages[id] {
            summary.usageByModel[previous.model, default: TokenUsage()] -= previous.usage
            if let price = ModelPricing.price(for: previous.model) {
                cost -= price.cost(of: previous.usage, fast: previous.fast)
            }
        } else {
            summary.requestCount += 1
        }
        messages[id] = (model, tokens, fast)
        summary.usageByModel[model, default: TokenUsage()] += tokens
        if let price = ModelPricing.price(for: model) {
            cost += price.cost(of: tokens, fast: fast)
        } else {
            unpricedModels.insert(model)
        }

        if let date {
            summary.lastActivity = max(summary.lastActivity ?? date, date)
        }
        // Subagent requests have their own, smaller context; the main thread is what fills up.
        if entry.isSidechain != true {
            summary.model = model
            summary.contextTokens = tokens.prompt
            summary.contextWindow = ModelPricing.price(for: model)?.contextWindow
            if let stop = message.stop_reason { summary.lastStopReason = stop }
        }
    }

    /// Tool calls live in `message.content` blocks: `tool_use` in assistant lines, the matching
    /// `tool_result` in the next user line. Inputs are free-form JSON, hence JSONSerialization.
    private mutating func ingestTools(_ line: Data) {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let message = entry["message"] as? [String: Any],
              let blocks = message["content"] as? [[String: Any]]
        else { return }
        let date = (entry["timestamp"] as? String).flatMap { try? Self.timestampFormat.parse($0) } ?? Date()

        for block in blocks {
            switch block["type"] as? String {
            case "tool_use":
                guard let id = block["id"] as? String, let name = block["name"] as? String,
                      !summary.actions.contains(where: { $0.id == id })
                else { continue }
                let input = block["input"] as? [String: Any] ?? [:]
                summary.toolCounts[name, default: 0] += 1
                summary.actions.append(AgentAction(
                    id: id, tool: name, summary: Self.describe(tool: name, input: input),
                    detail: input["description"] as? String, startedAt: date
                ))
                if summary.actions.count > ClaudeTranscriptSummary.actionLimit {
                    summary.actions.removeFirst(summary.actions.count - ClaudeTranscriptSummary.actionLimit)
                }
            case "tool_result":
                guard let id = block["tool_use_id"] as? String,
                      let index = summary.actions.lastIndex(where: { $0.id == id })
                else { continue }
                summary.actions[index].finishedAt = date
                summary.actions[index].failed = block["is_error"] as? Bool ?? false
                summary.actions[index].outputPreview = Self.preview(block["content"])
            default:
                continue
            }
        }
    }

    /// The one argument worth showing for each tool.
    static func describe(tool: String, input: [String: Any]) -> String {
        let keys = ["command", "file_path", "notebook_path", "path", "url", "query", "pattern", "prompt", "skill"]
        for key in keys {
            if let value = input[key] as? String, !value.isEmpty {
                return value.count > 500 ? String(value.prefix(500)) + "…" : value
            }
        }
        if let todos = input["todos"] as? [Any] { return "\(todos.count) tasks" }
        return ""
    }

    private static func preview(_ content: Any?) -> String? {
        var text: String?
        if let string = content as? String {
            text = string
        } else if let blocks = content as? [[String: Any]] {
            text = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        guard let text, !text.isEmpty else { return nil }
        return text.count > 600 ? String(text.prefix(600)) + "…" : text
    }

    private mutating func finish() {
        summary.costUSD = unpricedModels.isEmpty ? cost : nil
    }
}

private struct TranscriptLine: Decodable {
    let type: String?
    let timestamp: String?
    let isSidechain: Bool?
    let message: Message?

    struct Message: Decodable {
        let id: String?
        let model: String?
        let stop_reason: String?
        let usage: Usage?
    }

    struct Usage: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
        let cache_read_input_tokens: Int?
        let cache_creation_input_tokens: Int?
        let cache_creation: CacheCreation?
        let speed: String?
    }

    struct CacheCreation: Decodable {
        let ephemeral_5m_input_tokens: Int?
        let ephemeral_1h_input_tokens: Int?
    }
}
