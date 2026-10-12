import Foundation
import SQLite3

enum SQLValue: Sendable {
    case int(Int64)
    case double(Double)
    case text(String)
    case null

    static func optional(_ value: String?) -> SQLValue { value.map(SQLValue.text) ?? .null }
    static func optional(_ value: Double?) -> SQLValue { value.map(SQLValue.double) ?? .null }
    static func optional(_ value: Int?) -> SQLValue { value.map { .int(Int64($0)) } ?? .null }
    static func date(_ value: Date) -> SQLValue { .double(value.timeIntervalSince1970) }
    static func optional(_ value: Date?) -> SQLValue { value.map(date) ?? .null }
}

struct SQLiteError: Error, CustomStringConvertible {
    let description: String
}

/// Minimal SQLite wrapper: one connection, prepared statements, typed column reads.
/// Not thread-safe; owned by `HistoryStore`, which is an actor.
final class SQLiteConnection {
    private var handle: OpaquePointer?

    init(path: String) throws {
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK
        else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open \(path)"
            sqlite3_close(handle)
            throw SQLiteError(description: message)
        }
        sqlite3_busy_timeout(handle, 2000)
    }

    deinit {
        sqlite3_close(handle)
    }

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(error)
            throw SQLiteError(description: message)
        }
    }

    func run(_ sql: String, _ values: [SQLValue] = []) throws {
        let statement = try prepare(sql, values)
        _ = try statement.step()
    }

    func query<T>(_ sql: String, _ values: [SQLValue] = [], row: (Row) -> T) throws -> [T] {
        let statement = try prepare(sql, values)
        var result: [T] = []
        while try statement.step() {
            result.append(row(Row(statement: statement.pointer)))
        }
        return result
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String, _ values: [SQLValue]) throws -> Statement {
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &pointer, nil) == SQLITE_OK, let pointer else {
            throw SQLiteError(description: String(cString: sqlite3_errmsg(handle)) + " in: " + sql)
        }
        let statement = Statement(pointer: pointer, connection: handle)
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case .int(let number): sqlite3_bind_int64(pointer, position, number)
            case .double(let number): sqlite3_bind_double(pointer, position, number)
            case .text(let text): sqlite3_bind_text(pointer, position, text, -1, Self.transient)
            case .null: sqlite3_bind_null(pointer, position)
            }
        }
        return statement
    }

    /// SQLITE_TRANSIENT: SQLite copies the bound string.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    final class Statement {
        let pointer: OpaquePointer
        private let connection: OpaquePointer?

        init(pointer: OpaquePointer, connection: OpaquePointer?) {
            self.pointer = pointer
            self.connection = connection
        }

        deinit {
            sqlite3_finalize(pointer)
        }

        /// - Returns: `true` while rows are available.
        func step() throws -> Bool {
            switch sqlite3_step(pointer) {
            case SQLITE_ROW: return true
            case SQLITE_DONE: return false
            default: throw SQLiteError(description: String(cString: sqlite3_errmsg(connection)))
            }
        }
    }

    struct Row {
        let statement: OpaquePointer

        func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }
        func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
        func double(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }
        func date(_ column: Int32) -> Date? {
            isNull(column) ? nil : Date(timeIntervalSince1970: double(column))
        }
        func optionalDouble(_ column: Int32) -> Double? { isNull(column) ? nil : double(column) }
        func optionalInt(_ column: Int32) -> Int? { isNull(column) ? nil : int(column) }
    }
}
