import Foundation
import SQLite3

/// Error carrying SQLite's result code and message.
public struct SQLiteError: Error, CustomStringConvertible {
    public let code: Int32
    public let message: String
    public var description: String { "SQLite error \(code): \(message)" }
}

/// Minimal wrapper over the system SQLite C API. Not thread-safe on purpose:
/// it is owned and serialised by the `SearchIndex` actor.
final class SQLiteDatabase {
    private(set) var handle: OpaquePointer?

    init(url: URL) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        let rc = sqlite3_open_v2(url.path(percentEncoded: false), &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close_v2(db)
            throw SQLiteError(code: rc, message: message)
        }
        handle = db
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    /// Runs one or more statements without results.
    func execute(_ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        if rc != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(errorMessage)
            throw SQLiteError(code: rc, message: message)
        }
    }

    func prepare(_ sql: String) throws -> Statement {
        var statement: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard rc == SQLITE_OK, let statement else { throw lastError(rc) }
        return Statement(statement: statement, db: self)
    }

    /// Runs `body` inside a transaction, rolling back on error.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }

    func lastError(_ code: Int32) -> SQLiteError {
        SQLiteError(code: code, message: String(cString: sqlite3_errmsg(handle)))
    }

    /// A prepared statement. Bind indexes start at 1, column indexes at 0.
    final class Statement {
        private let statement: OpaquePointer
        private unowned let db: SQLiteDatabase

        /// Tells SQLite to copy bound strings.
        private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        fileprivate init(statement: OpaquePointer, db: SQLiteDatabase) {
            self.statement = statement
            self.db = db
        }

        deinit {
            sqlite3_finalize(statement)
        }

        @discardableResult
        func bind(_ values: [SQLiteValue?]) throws -> Statement {
            for (offset, value) in values.enumerated() {
                let index = Int32(offset + 1)
                let rc: Int32
                switch value {
                case nil: rc = sqlite3_bind_null(statement, index)
                case .integer(let int)?: rc = sqlite3_bind_int64(statement, index, int)
                case .real(let double)?: rc = sqlite3_bind_double(statement, index, double)
                case .text(let string)?: rc = sqlite3_bind_text(statement, index, string, -1, Self.transient)
                }
                guard rc == SQLITE_OK else { throw db.lastError(rc) }
            }
            return self
        }

        /// Advances to the next row; returns `false` when done.
        func step() throws -> Bool {
            let rc = sqlite3_step(statement)
            switch rc {
            case SQLITE_ROW: return true
            case SQLITE_DONE: return false
            default: throw db.lastError(rc)
            }
        }

        /// Steps once for statements without results, then resets for reuse.
        func run(_ values: [SQLiteValue?] = []) throws {
            try bind(values)
            _ = try step()
            reset()
        }

        func reset() {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }

        func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func double(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
    }
}

enum SQLiteValue {
    case integer(Int64)
    case real(Double)
    case text(String)
}

extension SQLiteValue {
    static func int(_ value: Int?) -> SQLiteValue? { value.map { .integer(Int64($0)) } }
}
