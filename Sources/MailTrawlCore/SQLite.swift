import Foundation
import SQLite3

public struct SQLiteError: Error, CustomStringConvertible {
    public let code: Int32
    public let message: String
    public var description: String { "SQLite error \(code): \(message)" }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Asks a running query to stop. Cancelling a Swift task doesn't reach work
/// already inside SQLite; this does.
public final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    /// Runs `work` off the calling thread, cancelling its token if the
    /// calling task is cancelled.
    public static func run<T: Sendable>(priority: TaskPriority,
                                        _ work: @escaping @Sendable (CancelToken) throws -> T) async -> Result<T, Error> {
        let token = CancelToken()
        return await withTaskCancellationHandler {
            await Task.detached(priority: priority) { Result { try work(token) } }.value
        } onCancel: {
            token.cancel()
        }
    }
}

/// A minimal SQLite connection wrapper. Each instance serializes its own use
/// with a lock, so a connection may be shared across threads, but callers
/// should prefer one connection per role (writer, reader).
public final class Database: @unchecked Sendable {
    let handle: OpaquePointer
    private let lock = NSRecursiveLock()

    /// Opens a database. With `readOnly`, the file is opened via a
    /// `mode=ro` URI: SQLite never writes to the database file itself.
    public init(path: String, readOnly: Bool = false) throws {
        var db: OpaquePointer?
        let flags: Int32
        let name: String
        if readOnly {
            var comps = URLComponents()
            comps.scheme = "file"
            comps.path = path
            comps.queryItems = [URLQueryItem(name: "mode", value: "ro")]
            name = comps.string ?? "file:\(path)?mode=ro"
            flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX
        } else {
            name = path
            flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        }
        let rc = sqlite3_open_v2(name, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open \(path)"
            if let db { sqlite3_close_v2(db) }
            throw SQLiteError(code: rc, message: msg)
        }
        handle = db
        sqlite3_busy_timeout(db, 10_000)
    }

    deinit { sqlite3_close_v2(handle) }

    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    /// Runs `body` with the connection to itself, stopping whatever SQLite is
    /// doing once `token` is cancelled. Throws `CancellationError` if so,
    /// also when the cancellation came while waiting for the connection.
    func withLock<T>(cancel token: CancelToken?, _ body: () throws -> T) throws -> T {
        try withLock {
            guard let token else { return try body() }
            if token.isCancelled { throw CancellationError() }
            sqlite3_progress_handler(handle, 2000, { p in
                Unmanaged<CancelToken>.fromOpaque(p!).takeUnretainedValue().isCancelled ? 1 : 0
            }, Unmanaged.passUnretained(token).toOpaque())
            defer { sqlite3_progress_handler(handle, 0, nil, nil) }
            do {
                return try withExtendedLifetime(token) { try body() }
            } catch let e as SQLiteError where e.code == SQLITE_INTERRUPT {
                throw CancellationError()
            }
        }
    }

    var errorMessage: String { String(cString: sqlite3_errmsg(handle)) }

    public func exec(_ sql: String) throws {
        try withLock {
            var err: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(handle, sql, nil, nil, &err)
            if rc != SQLITE_OK {
                let msg = err.map { String(cString: $0) } ?? errorMessage
                sqlite3_free(err)
                throw SQLiteError(code: rc, message: msg)
            }
        }
    }

    public func prepare(_ sql: String) throws -> Statement {
        try withLock {
            var stmt: OpaquePointer?
            let rc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
            guard rc == SQLITE_OK, let stmt else {
                throw SQLiteError(code: rc, message: "\(errorMessage) in: \(sql)")
            }
            return Statement(db: self, stmt: stmt)
        }
    }

    /// Runs `body` inside BEGIN IMMEDIATE / COMMIT, rolling back on error.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try withLock {
            try exec("BEGIN IMMEDIATE")
            do {
                let result = try body()
                try exec("COMMIT")
                return result
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
        }
    }

    public var changes: Int { Int(sqlite3_changes(handle)) }
}

public enum SQLValue {
    case int(Int64)
    case double(Double)
    case text(String)
    case null
}

public final class Statement {
    let db: Database
    let stmt: OpaquePointer

    init(db: Database, stmt: OpaquePointer) {
        self.db = db
        self.stmt = stmt
    }

    deinit { sqlite3_finalize(stmt) }

    @discardableResult
    public func bind(_ values: [SQLValue]) throws -> Statement {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
        for (i, v) in values.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch v {
            case .int(let n): rc = sqlite3_bind_int64(stmt, idx, n)
            case .double(let d): rc = sqlite3_bind_double(stmt, idx, d)
            // With its length: SQLite would otherwise stop at a NUL character.
            case .text(let s): rc = sqlite3_bind_text(stmt, idx, s, Int32(s.utf8.count), SQLITE_TRANSIENT)
            case .null: rc = sqlite3_bind_null(stmt, idx)
            }
            if rc != SQLITE_OK { throw SQLiteError(code: rc, message: db.errorMessage) }
        }
        return self
    }

    @discardableResult
    public func bind(_ values: SQLValue...) throws -> Statement { try bind(values) }

    /// Steps once. Returns true when a row is available.
    public func step() throws -> Bool {
        let rc = sqlite3_step(stmt)
        switch rc {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw SQLiteError(code: rc, message: db.errorMessage)
        }
    }

    /// Executes a statement that returns no rows.
    public func run(_ values: SQLValue...) throws {
        try db.withLock {
            try bind(values)
            while try step() {}
            sqlite3_reset(stmt)
        }
    }

    /// Iterates over all result rows.
    public func forEach(_ values: [SQLValue] = [], _ body: (Row) throws -> Void) throws {
        try db.withLock {
            try bind(values)
            defer { sqlite3_reset(stmt) }
            let row = Row(stmt: stmt)
            while try step() { try body(row) }
        }
    }
}

public struct Row {
    let stmt: OpaquePointer

    public func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
    public func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
    public func isNull(_ i: Int32) -> Bool { sqlite3_column_type(stmt, i) == SQLITE_NULL }
    public func text(_ i: Int32) -> String? {
        guard let p = sqlite3_column_text(stmt, i) else { return nil }
        let bytes = UnsafeBufferPointer(start: p, count: Int(sqlite3_column_bytes(stmt, i)))
        return String(decoding: bytes, as: UTF8.self)
    }
    public func string(_ i: Int32) -> String { text(i) ?? "" }
}
