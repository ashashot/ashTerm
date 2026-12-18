import Foundation
import Synchronization
import Testing
@testable import AshCore

/// The room context of history agents (section 8 of the launch scheme) and the migration
/// that adds its columns: old records stay readable, missing data reads as nil, never as 0.
@Suite struct HistoryRoomContextTests {
    private let t0 = Date(timeIntervalSince1970: 1_791_800_000)

    private func makeStore() throws -> HistoryStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-history-\(UUID()).sqlite")
        return try HistoryStore(url: url)
    }

    @Test func roomContextRoundTrips() async throws {
        let store = try makeStore()
        try await store.startSession(HistorySession(id: "s1", name: "room", directory: "/w/room", startedAt: t0))
        try await store.saveAgent(HistoryAgent(
            sessionID: "s1", agentSessionID: "c1", label: "Claude Code", name: nil, model: nil,
            firstSeen: t0, lastSeen: t0 + 1, usage: TokenUsage(input: 1), costUSD: nil, requests: 1,
            billing: .subscription, roomAgentID: "dev-qa", roleID: "qa", taskID: "ab12cd34",
            parentTaskID: "ef56ab78", taskBindingEstimated: true, instructionsTokens: 1234))
        let agent = try #require(try await store.agents(sessionID: "s1").first)
        #expect(agent.roomAgentID == "dev-qa")
        #expect(agent.roleID == "qa")
        #expect(agent.taskID == "ab12cd34")
        #expect(agent.parentTaskID == "ef56ab78")
        #expect(agent.taskBindingEstimated == true)
        #expect(agent.instructionsTokens == 1234)
        #expect(agent.reasoningTokens == nil)
        // The usage records carry the room fields too.
        let record = try #require(try await store.usage(from: .distantPast, to: .distantFuture).first)
        #expect(record.agent.roomAgentID == "dev-qa")
        #expect(record.sessionName == "room")
        #expect(record.directory == "/w/room")
    }

    @Test func parentFollowsTheTask() async throws {
        let store = try makeStore()
        try await store.startSession(HistorySession(id: "s1", name: "room", directory: "/w", startedAt: t0))
        func save(task: String?, parent: String?) async throws -> HistoryAgent? {
            try await store.saveAgent(HistoryAgent(
                sessionID: "s1", agentSessionID: "c1", label: "Claude Code", name: nil, model: nil,
                firstSeen: t0, lastSeen: t0 + 1, usage: TokenUsage(input: 1), costUSD: nil, requests: 1,
                taskID: task, parentTaskID: parent))
            return try await store.agents(sessionID: "s1").first
        }
        _ = try await save(task: "ab12cd34", parent: "ef56ab78")
        #expect(try await save(task: nil, parent: nil)?.parentTaskID == "ef56ab78")
        let next = try await save(task: "11112222", parent: nil)
        #expect(next?.taskID == "11112222" && next?.parentTaskID == nil)
    }

    @Test func missingRoomDataStaysNil() async throws {
        let store = try makeStore()
        try await store.startSession(HistorySession(id: "s1", name: "shop", directory: "/w", startedAt: t0))
        try await store.saveAgent(HistoryAgent(
            sessionID: "s1", agentSessionID: "c1", label: "Claude Code", name: nil, model: nil,
            firstSeen: t0, lastSeen: t0 + 1, usage: TokenUsage(input: 1), costUSD: 0.1, requests: 1))
        let agent = try #require(try await store.agents(sessionID: "s1").first)
        #expect(agent.roomAgentID == nil && agent.roleID == nil && agent.taskID == nil)
        #expect(agent.parentTaskID == nil && agent.taskBindingEstimated == nil)
        #expect(agent.instructionsTokens == nil && agent.reasoningTokens == nil)
        // A later write without the context does not erase what was recorded.
        try await store.saveAgent(HistoryAgent(
            sessionID: "s1", agentSessionID: "c1", label: "Claude Code", name: nil, model: nil,
            firstSeen: t0, lastSeen: t0 + 2, usage: TokenUsage(input: 2), costUSD: 0.2, requests: 2))
        let kept = try #require(try await store.agents(sessionID: "s1").first)
        #expect(kept.usage.input == 2)
    }

    /// A database from two versions back: the agents table without billing and the room columns.
    @Test func migratesFromVersion1() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-history-\(UUID()).sqlite")
        let db = try SQLiteConnection(path: url.path)
        try db.execute("""
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, directory TEXT NOT NULL,
            started_at REAL NOT NULL, ended_at REAL, git_branch TEXT, output_path TEXT,
            cpu_peak REAL NOT NULL DEFAULT 0, memory_peak INTEGER NOT NULL DEFAULT 0,
            process_peak INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE commands (
            id INTEGER PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            command TEXT NOT NULL, directory TEXT, started_at REAL NOT NULL, ended_at REAL, exit_code INTEGER
        );
        CREATE TABLE agents (
            session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            agent_session_id TEXT NOT NULL, label TEXT NOT NULL, name TEXT, model TEXT,
            first_seen REAL NOT NULL, last_seen REAL NOT NULL,
            input INTEGER NOT NULL, output INTEGER NOT NULL, cache_read INTEGER NOT NULL,
            cache_write_5m INTEGER NOT NULL, cache_write_1h INTEGER NOT NULL,
            cost REAL, requests INTEGER NOT NULL,
            PRIMARY KEY (session_id, agent_session_id)
        );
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
        INSERT INTO sessions (id, name, directory, started_at) VALUES ('old1', 'old shop', '/w', \(t0.timeIntervalSince1970));
        INSERT INTO agents (session_id, agent_session_id, label, name, model, first_seen, last_seen,
            input, output, cache_read, cache_write_5m, cache_write_1h, cost, requests)
        VALUES ('old1', 'c1', 'Claude Code', 'cart', NULL, \(t0.timeIntervalSince1970),
            \(t0.timeIntervalSince1970 + 1), 5, 5, 0, 0, 0, NULL, 1);
        PRAGMA user_version = 1;
        """)
        let store = try HistoryStore(url: url)
        let agent = try #require(try await store.agents(sessionID: "old1").first)
        // billing defaults to api; the room columns stay NULL, never 0.
        #expect(agent.billing == .api)
        #expect(agent.costUSD == nil)
        #expect(agent.roomAgentID == nil && agent.instructionsTokens == nil && agent.reasoningTokens == nil)
        #expect(agent.taskBindingEstimated == nil)
    }

    /// A database from the previous version: the agents table without the room columns.
    @Test func migratesFromTheOldSchema() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ashterm-history-\(UUID()).sqlite")
        let db = try SQLiteConnection(path: url.path)
        try db.execute("""
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, directory TEXT NOT NULL,
            started_at REAL NOT NULL, ended_at REAL, git_branch TEXT, output_path TEXT,
            cpu_peak REAL NOT NULL DEFAULT 0, memory_peak INTEGER NOT NULL DEFAULT 0,
            process_peak INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE commands (
            id INTEGER PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            command TEXT NOT NULL, directory TEXT, started_at REAL NOT NULL, ended_at REAL, exit_code INTEGER
        );
        CREATE TABLE agents (
            session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            agent_session_id TEXT NOT NULL, label TEXT NOT NULL, name TEXT, model TEXT,
            first_seen REAL NOT NULL, last_seen REAL NOT NULL,
            input INTEGER NOT NULL, output INTEGER NOT NULL, cache_read INTEGER NOT NULL,
            cache_write_5m INTEGER NOT NULL, cache_write_1h INTEGER NOT NULL,
            cost REAL, requests INTEGER NOT NULL, billing TEXT NOT NULL DEFAULT 'api',
            PRIMARY KEY (session_id, agent_session_id)
        );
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
        INSERT INTO sessions (id, name, directory, started_at) VALUES ('old', 'old shop', '/w', \(t0.timeIntervalSince1970));
        INSERT INTO agents (session_id, agent_session_id, label, name, model, first_seen, last_seen,
            input, output, cache_read, cache_write_5m, cache_write_1h, cost, requests, billing)
        VALUES ('old', 'c1', 'Claude Code', 'cart', 'claude-opus-5-5', \(t0.timeIntervalSince1970),
            \(t0.timeIntervalSince1970 + 1), 10, 20, 30, 0, 0, 0.5, 2, 'api');
        PRAGMA user_version = 2;
        """)
        let store = try HistoryStore(url: url)
        let agents = try await store.agents(sessionID: "old")
        let agent = try #require(agents.first)
        #expect(agent.name == "cart" && agent.model == "claude-opus-5-5")
        #expect(agent.usage.input == 10 && agent.usage.cacheRead == 30)
        #expect(agent.costUSD == 0.5)
        // What the old version never recorded reads as nil, not as 0.
        #expect(agent.roomAgentID == nil && agent.instructionsTokens == nil && agent.reasoningTokens == nil)
        #expect(agent.taskBindingEstimated == nil)
    }
}
