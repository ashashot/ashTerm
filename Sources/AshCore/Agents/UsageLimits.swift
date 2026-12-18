import Foundation

/// The subscription's rate limits, as Claude Code reports them to its status line.
/// They belong to the account, not to a project or a session.
public struct UsageLimits: Codable, Sendable, Equatable {
    public struct Window: Codable, Sendable, Equatable {
        public var usedPercent: Double
        public var resetsAt: Date?
    }

    public var fiveHour: Window?
    public var sevenDay: Window?
    public var updatedAt: Date

    /// Which of the subscription windows has run out — the trigger for falling back to a
    /// local model, when the project allows it.
    public enum ReachedWindow: String, Sendable, CaseIterable, Identifiable {
        case fiveHour
        case sevenDay

        public var id: String { rawValue }
    }

    /// The window that reached its limit, or nil while both have room.
    public var reachedWindow: ReachedWindow? {
        if (fiveHour?.usedPercent ?? 0) >= 100 { return .fiveHour }
        if (sevenDay?.usedPercent ?? 0) >= 100 { return .sevenDay }
        return nil
    }

    /// Signs an agent hit its quota in its own output — the second trigger for the fallback,
    /// after the subscription windows. The app matches these in the session output; the list
    /// stays small on purpose: a false positive would switch the agent to a local model
    /// mid-task, and the switch is announced, never silent.
    public static let quotaErrorMarkers: [String] = [
        "quota exceeded", "exceeded your current quota", "insufficient_quota", "out of quota",
        "quota has been", "rate limit exceeded", "rate limit reached", "rate_limit exceeded",
        "rate_limit_exceeded", "hit your limit", "hit your usage limit", "reached your usage limit",
        "usage limit reached", "limit reached", "out of credits", "insufficient credits",
        "resource_exhausted", "resource exhausted",
    ]

    /// Whether the agent's output reports a quota or rate-limit error.
    public static func reportsQuotaError(in text: String) -> Bool {
        let lower = text.lowercased()
        return quotaErrorMarkers.contains { lower.contains($0) }
    }

    /// How a program's own error line opens, once bullets and box characters are stripped.
    /// Code, tests and prose that merely mention a marker open differently (a quote, `#expect`,
    /// `//`, a verb), so showing this very file does not look like an error.
    static let quotaErrorLineStarts: [String] = [
        "error", "api error", "claude usage limit", "claude ai usage limit", "stream error", "unexpected status", "{\"error\"", "429 ", "status 429", "you've hit", "you have hit", "you've reached",
        "you have reached", "5-hour limit", "5 hour limit", "7-day limit", "weekly limit", "usage limit",
        "rate limit", "rate_limit", "quota", "resource_exhausted", "resource exhausted", "insufficient",
        "out of credits",
    ]

    /// Whether the last lines of an agent's screen report a quota error: a line that opens like
    /// an error message of the program and carries a marker (in it or in its wrapped next line).
    /// Only the bottom counts: the message an agent stops with sits there.
    public static func reportsQuotaError(onScreen screen: String, lastLines: Int = 12) -> Bool {
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: true).suffix(lastLines).map(String.init)
        let noise = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "■●⎿│┃>⚠✗✕✖❌!▌└├─["))
        for (index, line) in lines.enumerated() {
            let start = String(line.unicodeScalars.drop { noise.contains($0) }).lowercased()
            guard quotaErrorLineStarts.contains(where: start.hasPrefix) else { continue }
            let wrapped = index + 1 < lines.count ? lines[index + 1] : ""
            if reportsQuotaError(in: line + "\n" + wrapped) { return true }
        }
        return false
    }

    /// Whether a subscription window has run out and has not reset yet.
    public func isExhausted(at date: Date = Date()) -> Bool {
        [fiveHour, sevenDay].contains { window in
            guard let window, window.usedPercent >= 100 else { return false }
            return window.resetsAt.map { $0 > date } ?? true
        }
    }

    /// Reads the JSON Claude Code feeds a status line; `nil` when it carries no limits.
    public static func parse(statusInput: Data, at date: Date = Date()) -> UsageLimits? {
        guard let object = try? JSONSerialization.jsonObject(with: statusInput) as? [String: Any],
              let limits = object["rate_limits"] as? [String: Any]
        else { return nil }
        func window(_ key: String) -> Window? {
            guard let value = limits[key] as? [String: Any],
                  let used = (value["used_percentage"] as? NSNumber)?.doubleValue
            else { return nil }
            let resets = (value["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                ?? (value["resets_at"] as? String).flatMap { try? Date($0, strategy: .iso8601) }
            return Window(usedPercent: used, resetsAt: resets)
        }
        let result = UsageLimits(fiveHour: window("five_hour"), sevenDay: window("seven_day"), updatedAt: date)
        return result.fiveHour == nil && result.sevenDay == nil ? nil : result
    }

    public static var fileURL: URL {
        URL(fileURLWithPath: ControlSocket.path).deletingLastPathComponent().appendingPathComponent("limits.json")
    }

    public static func load(from url: URL = fileURL) -> UsageLimits? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UsageLimits.self, from: data)
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// The status line the user had set up, which ashTerm's one stands in front of:
    /// the project's settings win over the user's, as in Claude Code.
    public static func userStatusCommand(projectDirectory: String?, configDirectory: URL) -> String? {
        var files: [URL] = []
        if let projectDirectory {
            let claude = URL(fileURLWithPath: projectDirectory).appendingPathComponent(".claude")
            files = [claude.appendingPathComponent("settings.local.json"), claude.appendingPathComponent("settings.json")]
        }
        files.append(configDirectory.appendingPathComponent("settings.json"))
        for file in files {
            guard let data = try? Data(contentsOf: file),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let line = object["statusLine"] as? [String: Any],
                  let command = line["command"] as? String, !command.isEmpty
            else { continue }
            // Never call ourselves.
            return command.contains("ashterm") && command.hasSuffix(" statusline") ? nil : command
        }
        return nil
    }
}
