import Foundation

public struct HistorySession: Sendable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var directory: String
    public var startedAt: Date
    public var endedAt: Date?
    public var gitBranch: String?
    /// Plain-text snapshot of the terminal output, if one was saved.
    public var outputPath: String?
    public var cpuPeak: Double
    public var memoryPeak: UInt64
    public var processPeak: Int
    // Aggregates, filled when reading.
    public var tokens: Int = 0
    public var costUSD: Double = 0
    public var commandCount: Int = 0
    public var agentLabels: [String] = []

    public init(id: String, name: String, directory: String, startedAt: Date, endedAt: Date? = nil,
                gitBranch: String? = nil, outputPath: String? = nil, cpuPeak: Double = 0,
                memoryPeak: UInt64 = 0, processPeak: Int = 0) {
        self.id = id
        self.name = name
        self.directory = directory
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.gitBranch = gitBranch
        self.outputPath = outputPath
        self.cpuPeak = cpuPeak
        self.memoryPeak = memoryPeak
        self.processPeak = processPeak
    }
}

public struct HistoryCommand: Sendable, Identifiable, Equatable {
    public let id: Int64
    public let sessionID: String
    public let command: String
    public let directory: String?
    public let startedAt: Date
    public var endedAt: Date?
    public var exitCode: Int?
}

public struct HistoryAgent: Sendable, Equatable {
    public let sessionID: String
    public let agentSessionID: String
    public var label: String
    public var name: String?
    public var model: String?
    public var firstSeen: Date
    public var lastSeen: Date
    public var usage: TokenUsage
    /// `nil` on a subscription, where there is no per-token bill, or when the model has no known price.
    public var costUSD: Double?
    public var requests: Int
    public var billing: ClaudeBilling
    /// The room agent's ID, when the session belongs to a project room agent.
    public var roomAgentID: String?
    public var roleID: String?
    /// The task the agent works on, when known; `nil` when none or unknown.
    public var taskID: String?
    /// The task the task at hand descends from; `nil` when there is none.
    public var parentTaskID: String?
    /// `true` when the agent had several tasks in progress, so the task binding is a guess;
    /// `nil` when no binding was recorded.
    public var taskBindingEstimated: Bool?
    /// Rough size of the launch instructions in tokens. Always an estimate, never a provider figure.
    public var instructionsTokens: Int?
    /// Reasoning tokens, when the provider reports them; `nil` when it does not.
    public var reasoningTokens: Int?

    public init(sessionID: String, agentSessionID: String, label: String, name: String?, model: String?,
                firstSeen: Date, lastSeen: Date, usage: TokenUsage, costUSD: Double?, requests: Int,
                billing: ClaudeBilling = .api, roomAgentID: String? = nil, roleID: String? = nil,
                taskID: String? = nil, parentTaskID: String? = nil, taskBindingEstimated: Bool? = nil,
                instructionsTokens: Int? = nil, reasoningTokens: Int? = nil) {
        self.sessionID = sessionID
        self.agentSessionID = agentSessionID
        self.label = label
        self.name = name
        self.model = model
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.usage = usage
        self.costUSD = costUSD
        self.requests = requests
        self.billing = billing
        self.roomAgentID = roomAgentID
        self.roleID = roleID
        self.taskID = taskID
        self.parentTaskID = parentTaskID
        self.taskBindingEstimated = taskBindingEstimated
        self.instructionsTokens = instructionsTokens
        self.reasoningTokens = reasoningTokens
    }
}

public struct HistoryProcess: Sendable, Equatable {
    public let sessionID: String
    public let identity: ProcessIdentity
    public var name: String
    public var command: String
    public var kind: String
    public var firstSeen: Date
    public var lastSeen: Date
    public var cpuPeak: Double
    public var memoryPeak: UInt64
    public var ports: [UInt16]

    public init(sessionID: String, identity: ProcessIdentity, name: String, command: String, kind: String,
                firstSeen: Date, lastSeen: Date, cpuPeak: Double, memoryPeak: UInt64, ports: [UInt16]) {
        self.sessionID = sessionID
        self.identity = identity
        self.name = name
        self.command = command
        self.kind = kind
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.cpuPeak = cpuPeak
        self.memoryPeak = memoryPeak
        self.ports = ports
    }
}

public struct HistoryEvent: Sendable, Equatable {
    public let sessionID: String
    public let at: Date
    /// `git-branch`, `attention`, `agent-finished`, `budget`, …
    public let kind: String
    public let detail: String?

    public init(sessionID: String, at: Date, kind: String, detail: String?) {
        self.sessionID = sessionID
        self.at = at
        self.kind = kind
        self.detail = detail
    }
}

/// Agent usage joined with its session, for reports.
public struct UsageRecord: Sendable, Equatable {
    public let sessionID: String
    public let sessionName: String
    public let directory: String
    public let day: Date
    public let agent: HistoryAgent
}

/// Everything ashTerm remembers about past and current sessions, in one SQLite file.
public actor HistoryStore {
    private let db: SQLiteConnection
    public nonisolated let url: URL

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        db = try SQLiteConnection(path: url.path)
        try db.execute("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;")
        try Self.migrate(db)
    }

    private static func migrate(_ db: SQLiteConnection) throws {
        let version = try db.query("PRAGMA user_version") { $0.int(0) }.first ?? 0
        if version >= 4 { return }
        if version >= 1 {
            // All steps and their user_version are one transaction: an interrupted migration
            // leaves the old schema whole.
            try db.transaction {
                if version < 2 {
                    try db.execute("ALTER TABLE agents ADD COLUMN billing TEXT NOT NULL DEFAULT 'api'; PRAGMA user_version = 2;")
                }
                if version < 3 {
                    // The room context of each agent; every column is nullable, old rows keep NULLs.
                    try db.execute("""
                    ALTER TABLE agents ADD COLUMN room_agent_id TEXT;
                    ALTER TABLE agents ADD COLUMN role_id TEXT;
                    ALTER TABLE agents ADD COLUMN task_id TEXT;
                    ALTER TABLE agents ADD COLUMN parent_task_id TEXT;
                    ALTER TABLE agents ADD COLUMN task_binding_estimated INTEGER;
                    ALTER TABLE agents ADD COLUMN instructions_tokens INTEGER;
                    ALTER TABLE agents ADD COLUMN reasoning_tokens INTEGER;
                    PRAGMA user_version = 3;
                    """)
                }
                if version < 4 {
                    // usage(from:to:) filters agents by last_seen and first_seen; without an
                    // index on last_seen that read is a full table scan that grows with the
                    // history. The window stays wide on purpose: a resumed conversation repeats
                    // what it cost before, and a narrow window would lose those records.
                    try db.execute("CREATE INDEX IF NOT EXISTS agents_last_seen ON agents(last_seen); PRAGMA user_version = 4;")
                }
            }
            return
        }
        try db.execute("""
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, directory TEXT NOT NULL,
            started_at REAL NOT NULL, ended_at REAL, git_branch TEXT, output_path TEXT,
            cpu_peak REAL NOT NULL DEFAULT 0, memory_peak INTEGER NOT NULL DEFAULT 0,
            process_peak INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX sessions_started ON sessions(started_at);
        CREATE TABLE commands (
            id INTEGER PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            command TEXT NOT NULL, directory TEXT, started_at REAL NOT NULL, ended_at REAL, exit_code INTEGER
        );
        CREATE INDEX commands_session ON commands(session_id, started_at);
        CREATE TABLE agents (
            session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            agent_session_id TEXT NOT NULL, label TEXT NOT NULL, name TEXT, model TEXT,
            first_seen REAL NOT NULL, last_seen REAL NOT NULL,
            input INTEGER NOT NULL, output INTEGER NOT NULL, cache_read INTEGER NOT NULL,
            cache_write_5m INTEGER NOT NULL, cache_write_1h INTEGER NOT NULL,
            cost REAL, requests INTEGER NOT NULL, billing TEXT NOT NULL DEFAULT 'api',
            room_agent_id TEXT, role_id TEXT, task_id TEXT, parent_task_id TEXT,
            task_binding_estimated INTEGER, instructions_tokens INTEGER, reasoning_tokens INTEGER,
            PRIMARY KEY (session_id, agent_session_id)
        );
        CREATE INDEX agents_last_seen ON agents(last_seen);
        CREATE TABLE processes (
            session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            pid INTEGER NOT NULL, start_time REAL NOT NULL, name TEXT NOT NULL, command TEXT NOT NULL,
            kind TEXT NOT NULL, first_seen REAL NOT NULL, last_seen REAL NOT NULL,
            cpu_peak REAL NOT NULL, memory_peak INTEGER NOT NULL, ports TEXT NOT NULL,
            PRIMARY KEY (session_id, pid, start_time)
        );
        CREATE TABLE events (
            session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            at REAL NOT NULL, kind TEXT NOT NULL, detail TEXT
        );
        CREATE INDEX events_session ON events(session_id, at);
        PRAGMA user_version = 4;
        """)
    }

    // MARK: Writing

    public func startSession(_ session: HistorySession) throws {
        try db.run(
            "INSERT OR REPLACE INTO sessions (id, name, directory, started_at, git_branch) VALUES (?, ?, ?, ?, ?)",
            [.text(session.id), .text(session.name), .text(session.directory), .date(session.startedAt),
             .optional(session.gitBranch)]
        )
    }

    /// Updates the live parts of a session; peaks only ever grow.
    public func updateSession(id: String, name: String, directory: String, gitBranch: String?,
                              cpu: Double, memory: UInt64, processes: Int) throws {
        try db.run("""
            UPDATE sessions SET name = ?, directory = ?, git_branch = COALESCE(?, git_branch),
                cpu_peak = MAX(cpu_peak, ?), memory_peak = MAX(memory_peak, ?), process_peak = MAX(process_peak, ?)
            WHERE id = ?
            """,
            [.text(name), .text(directory), .optional(gitBranch), .double(cpu), .int(Int64(memory)),
             .int(Int64(processes)), .text(id)])
    }

    public func endSession(id: String, at date: Date, outputPath: String?) throws {
        try db.run("UPDATE sessions SET ended_at = ?, output_path = COALESCE(?, output_path) WHERE id = ?",
                   [.date(date), .optional(outputPath), .text(id)])
    }

    /// Sessions left open by a crash or force quit end at the last thing we saw them do.
    public func closeDanglingSessions(except openIDs: Set<String> = []) throws {
        let dangling = try db.query("SELECT id FROM sessions WHERE ended_at IS NULL") { $0.text(0) ?? "" }
            .filter { !openIDs.contains($0) }
        for id in dangling {
            try db.run("""
                UPDATE sessions SET ended_at = MAX(started_at,
                    COALESCE((SELECT MAX(COALESCE(ended_at, started_at)) FROM commands WHERE session_id = ?1), 0),
                    COALESCE((SELECT MAX(last_seen) FROM processes WHERE session_id = ?1), 0),
                    COALESCE((SELECT MAX(last_seen) FROM agents WHERE session_id = ?1), 0))
                WHERE id = ?1
                """, [.text(id)])
        }
    }

    @discardableResult
    public func startCommand(sessionID: String, command: String, directory: String?, at date: Date) throws -> Int64 {
        try db.run("INSERT INTO commands (session_id, command, directory, started_at) VALUES (?, ?, ?, ?)",
                   [.text(sessionID), .text(command), .optional(directory), .date(date)])
        return db.lastInsertID
    }

    /// Finishes the session's latest unfinished command.
    public func finishCommand(sessionID: String, exitCode: Int?, at date: Date) throws {
        try db.run("""
            UPDATE commands SET ended_at = ?, exit_code = ?
            WHERE id = (SELECT id FROM commands WHERE session_id = ? AND ended_at IS NULL ORDER BY id DESC LIMIT 1)
            """, [.date(date), .optional(exitCode), .text(sessionID)])
    }

    public func saveAgent(_ agent: HistoryAgent) throws {
        try db.run("""
            INSERT INTO agents (session_id, agent_session_id, label, name, model, first_seen, last_seen,
                input, output, cache_read, cache_write_5m, cache_write_1h, cost, requests, billing,
                room_agent_id, role_id, task_id, parent_task_id, task_binding_estimated,
                instructions_tokens, reasoning_tokens)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (session_id, agent_session_id) DO UPDATE SET
                label = excluded.label, name = excluded.name, model = COALESCE(excluded.model, model),
                last_seen = excluded.last_seen, input = excluded.input, output = excluded.output,
                cache_read = excluded.cache_read, cache_write_5m = excluded.cache_write_5m,
                cache_write_1h = excluded.cache_write_1h, cost = excluded.cost, requests = excluded.requests,
                billing = excluded.billing,
                room_agent_id = COALESCE(excluded.room_agent_id, room_agent_id),
                role_id = COALESCE(excluded.role_id, role_id),
                task_id = COALESCE(excluded.task_id, task_id),
                parent_task_id = CASE WHEN excluded.task_id IS NULL THEN parent_task_id ELSE excluded.parent_task_id END,
                task_binding_estimated = COALESCE(excluded.task_binding_estimated, task_binding_estimated),
                instructions_tokens = COALESCE(excluded.instructions_tokens, instructions_tokens),
                reasoning_tokens = COALESCE(excluded.reasoning_tokens, reasoning_tokens)
            """,
            [.text(agent.sessionID), .text(agent.agentSessionID), .text(agent.label), .optional(agent.name),
             .optional(agent.model), .date(agent.firstSeen), .date(agent.lastSeen),
             .int(Int64(agent.usage.input)), .int(Int64(agent.usage.output)), .int(Int64(agent.usage.cacheRead)),
             .int(Int64(agent.usage.cacheWrite5m)), .int(Int64(agent.usage.cacheWrite1h)),
             .optional(agent.costUSD), .int(Int64(agent.requests)), .text(agent.billing.rawValue),
             .optional(agent.roomAgentID), .optional(agent.roleID), .optional(agent.taskID),
             .optional(agent.parentTaskID), .optional(agent.taskBindingEstimated.map { $0 ? 1 : 0 }),
             .optional(agent.instructionsTokens), .optional(agent.reasoningTokens)])
    }

    public func saveProcesses(_ processes: [HistoryProcess]) throws {
        try db.transaction {
            for process in processes {
                try db.run("""
                    INSERT INTO processes (session_id, pid, start_time, name, command, kind, first_seen, last_seen,
                        cpu_peak, memory_peak, ports)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (session_id, pid, start_time) DO UPDATE SET
                        name = excluded.name, command = excluded.command, kind = excluded.kind,
                        last_seen = excluded.last_seen, cpu_peak = MAX(cpu_peak, excluded.cpu_peak),
                        memory_peak = MAX(memory_peak, excluded.memory_peak),
                        ports = CASE WHEN excluded.ports = '' THEN ports ELSE excluded.ports END
                    """,
                    [.text(process.sessionID), .int(Int64(process.identity.pid)), .date(process.identity.startTime),
                     .text(process.name), .text(process.command), .text(process.kind), .date(process.firstSeen),
                     .date(process.lastSeen), .double(process.cpuPeak), .int(Int64(process.memoryPeak)),
                     .text(process.ports.map(String.init).joined(separator: ","))])
            }
        }
    }

    public func addEvent(_ event: HistoryEvent) throws {
        try db.run("INSERT INTO events (session_id, at, kind, detail) VALUES (?, ?, ?, ?)",
                   [.text(event.sessionID), .date(event.at), .text(event.kind), .optional(event.detail)])
    }

    /// Deletes sessions that ended before `date`.
    /// - Returns: their saved output files, for the caller to remove.
    @discardableResult
    public func deleteSessions(endedBefore date: Date) throws -> [String] {
        let paths = try db.query("SELECT output_path FROM sessions WHERE ended_at < ? AND output_path IS NOT NULL",
                                 [.date(date)]) { $0.text(0) }.compactMap(\.self)
        try db.run("DELETE FROM sessions WHERE ended_at < ?", [.date(date)])
        return paths
    }

    /// Deletes every closed session; sessions still open (`ended_at` unset) stay.
    /// - Returns: their saved output files, for the caller to remove.
    @discardableResult
    public func deleteAllEndedSessions() throws -> [String] {
        let paths = try db.query("SELECT output_path FROM sessions WHERE ended_at IS NOT NULL AND output_path IS NOT NULL")
            { $0.text(0) }.compactMap(\.self)
        try db.run("DELETE FROM sessions WHERE ended_at IS NOT NULL")
        return paths
    }

    /// Processes within 5 s of the start are ignored: they are helpers the shell's startup files run (head, tail…).
    /// Deletes a session in which nothing happened: no commands, agents, events or processes started after the shell's startup.
    /// - Returns: whether the session was deleted.
    @discardableResult
    public func deleteSessionIfEmpty(id: String) throws -> Bool {
        let used = try db.query("""
            SELECT EXISTS (SELECT 1 FROM commands WHERE session_id = ?1)
                OR EXISTS (SELECT 1 FROM agents WHERE session_id = ?1)
                OR EXISTS (SELECT 1 FROM events WHERE session_id = ?1)
                OR EXISTS (SELECT 1 FROM processes p WHERE p.session_id = ?1 AND p.kind != 'shell'
                    AND p.first_seen > (SELECT started_at FROM sessions WHERE id = ?1) + 5)
            """, [.text(id)]) { $0.int(0) }.first ?? 1
        guard used == 0 else { return false }
        try db.run("DELETE FROM sessions WHERE id = ?", [.text(id)])
        return true
    }

    public func deleteSession(id: String) throws -> String? {
        let path = try db.query("SELECT output_path FROM sessions WHERE id = ?", [.text(id)]) { $0.text(0) }.first ?? nil
        try db.run("DELETE FROM sessions WHERE id = ?", [.text(id)])
        return path
    }

    // MARK: Reading

    /// Most recent first. `search` matches name, folder, branch and command text.
    public func sessions(limit: Int = 500, search: String? = nil, endedOnly: Bool = false) throws -> [HistorySession] {
        var conditions: [String] = []
        var values: [SQLValue] = []
        if endedOnly { conditions.append("s.ended_at IS NOT NULL") }
        if let search = search?.trimmingCharacters(in: .whitespaces), !search.isEmpty {
            let pattern = "%" + search.replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
            conditions.append("""
                (s.name LIKE ?1 ESCAPE '\\' OR s.directory LIKE ?1 ESCAPE '\\' OR s.git_branch LIKE ?1 ESCAPE '\\'
                 OR EXISTS (SELECT 1 FROM commands c WHERE c.session_id = s.id AND c.command LIKE ?1 ESCAPE '\\')
                 OR EXISTS (SELECT 1 FROM agents a WHERE a.session_id = s.id AND (a.name LIKE ?1 ESCAPE '\\' OR a.label LIKE ?1 ESCAPE '\\')))
                """)
            values.append(.text(pattern))
        }
        let filter = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        values.append(.int(Int64(limit)))
        let limitIndex = values.count
        return try db.query("""
            SELECT s.id, s.name, s.directory, s.started_at, s.ended_at, s.git_branch, s.output_path,
                   s.cpu_peak, s.memory_peak, s.process_peak,
                   COALESCE((SELECT SUM(input + output + cache_read + cache_write_5m + cache_write_1h) FROM agents WHERE session_id = s.id), 0),
                   COALESCE((SELECT SUM(cost) FROM agents WHERE session_id = s.id AND billing = 'api'), 0),
                   (SELECT COUNT(*) FROM commands WHERE session_id = s.id),
                   (SELECT GROUP_CONCAT(DISTINCT label) FROM agents WHERE session_id = s.id)
            FROM sessions s \(filter)
            ORDER BY s.started_at DESC LIMIT ?\(limitIndex)
            """, values) { row in
            var session = HistorySession(
                id: row.text(0) ?? "", name: row.text(1) ?? "", directory: row.text(2) ?? "",
                startedAt: row.date(3) ?? .distantPast, endedAt: row.date(4), gitBranch: row.text(5),
                outputPath: row.text(6), cpuPeak: row.double(7), memoryPeak: UInt64(row.int(8)), processPeak: row.int(9)
            )
            session.tokens = row.int(10)
            session.costUSD = row.double(11)
            session.commandCount = row.int(12)
            session.agentLabels = (row.text(13) ?? "").split(separator: ",").map(String.init)
            return session
        }
    }

    public func commands(sessionID: String) throws -> [HistoryCommand] {
        try db.query("""
            SELECT id, session_id, command, directory, started_at, ended_at, exit_code
            FROM commands WHERE session_id = ? ORDER BY started_at
            """, [.text(sessionID)]) { row in
            HistoryCommand(id: Int64(row.int(0)), sessionID: row.text(1) ?? "", command: row.text(2) ?? "",
                           directory: row.text(3), startedAt: row.date(4) ?? .distantPast,
                           endedAt: row.date(5), exitCode: row.optionalInt(6))
        }
    }

    public func agents(sessionID: String) throws -> [HistoryAgent] {
        try db.query("SELECT \(Self.agentColumns) FROM agents WHERE session_id = ? ORDER BY first_seen",
                     [.text(sessionID)], row: Self.agent)
    }

    public func processes(sessionID: String) throws -> [HistoryProcess] {
        try db.query("""
            SELECT session_id, pid, start_time, name, command, kind, first_seen, last_seen, cpu_peak, memory_peak, ports
            FROM processes WHERE session_id = ? ORDER BY first_seen
            """, [.text(sessionID)]) { row in
            HistoryProcess(
                sessionID: row.text(0) ?? "",
                identity: ProcessIdentity(pid: Int32(row.int(1)), startTime: row.date(2) ?? .distantPast),
                name: row.text(3) ?? "", command: row.text(4) ?? "", kind: row.text(5) ?? "",
                firstSeen: row.date(6) ?? .distantPast, lastSeen: row.date(7) ?? .distantPast,
                cpuPeak: row.double(8), memoryPeak: UInt64(row.int(9)),
                ports: (row.text(10) ?? "").split(separator: ",").compactMap { UInt16($0) }
            )
        }
    }

    public func events(sessionID: String) throws -> [HistoryEvent] {
        try db.query("SELECT session_id, at, kind, detail FROM events WHERE session_id = ? ORDER BY at",
                      [.text(sessionID)]) { row in
            HistoryEvent(sessionID: row.text(0) ?? "", at: row.date(1) ?? .distantPast, kind: row.text(2) ?? "",
                         detail: row.text(3))
        }
    }

    /// Agent usage of sessions active in [from, to), for reports and budgets.
    public func usage(from: Date, to: Date) throws -> [UsageRecord] {
        try db.query("""
            SELECT \(Self.agentColumns.split(separator: ",").map { "a." + $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")),
                   s.name, s.directory
            FROM agents a JOIN sessions s ON s.id = a.session_id
            WHERE a.last_seen >= ? AND a.first_seen < ?
            ORDER BY a.first_seen
            """, [.date(from), .date(to)]) { row in
            let agent = Self.agent(row)
            // The columns of agentColumns come first; s.name and s.directory follow them.
            let extra = Int32(Self.agentColumns.split(separator: ",").count)
            return UsageRecord(sessionID: agent.sessionID, sessionName: row.text(extra) ?? "",
                               directory: row.text(extra + 1) ?? "", day: Calendar.current.startOfDay(for: agent.lastSeen),
                               agent: agent)
        }
    }

    private static let agentColumns = """
        session_id, agent_session_id, label, name, model, first_seen, last_seen, input, output, cache_read, \
        cache_write_5m, cache_write_1h, cost, requests, billing, room_agent_id, role_id, task_id, \
        parent_task_id, task_binding_estimated, instructions_tokens, reasoning_tokens
        """

    private static func agent(_ row: SQLiteConnection.Row) -> HistoryAgent {
        let billing = ClaudeBilling(rawValue: row.text(14) ?? "") ?? .api
        return HistoryAgent(
            sessionID: row.text(0) ?? "", agentSessionID: row.text(1) ?? "", label: row.text(2) ?? "",
            name: row.text(3), model: row.text(4), firstSeen: row.date(5) ?? .distantPast,
            lastSeen: row.date(6) ?? .distantPast,
            usage: TokenUsage(input: row.int(7), output: row.int(8), cacheRead: row.int(9),
                              cacheWrite5m: row.int(10), cacheWrite1h: row.int(11)),
            // Only the API sends a bill, whatever an older row holds.
            costUSD: billing == .api ? row.optionalDouble(12) : nil, requests: row.int(13),
            billing: billing,
            roomAgentID: row.text(15), roleID: row.text(16), taskID: row.text(17), parentTaskID: row.text(18),
            taskBindingEstimated: row.optionalInt(19).map { $0 != 0 },
            instructionsTokens: row.optionalInt(20).map { Int($0) },
            reasoningTokens: row.optionalInt(21).map { Int($0) }
        )
    }
}
