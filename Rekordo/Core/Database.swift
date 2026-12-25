import Foundation
import SQLite3

struct DatabaseError: Error, CustomStringConvertible { let description: String }

/// A thin, lock-guarded wrapper over SQLite. Any thread may call it; a transaction holds the
/// lock for its whole length, so a read-merge-write cannot lose an edit made in between.
final class Database: @unchecked Sendable {
    typealias Row = [String: Any]
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var statements: [String: OpaquePointer] = [:]
    private var depth = 0
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw DatabaseError(description: "open: \(message)")
        }
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close_v2(handle)
    }

    private var message: String { handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no database" }

    func exec(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        // DDL invalidates prepared statements' column lists, so start afresh.
        statements.values.forEach { sqlite3_finalize($0) }
        statements = [:]
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw DatabaseError(description: "\(message) in \(sql.prefix(120))") }
    }

    private func prepare(_ sql: String, _ values: [Any?]) throws -> OpaquePointer {
        let statement: OpaquePointer
        if let cached = statements[sql] {
            statement = cached
        } else {
            var made: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &made, nil) == SQLITE_OK, let made else {
                throw DatabaseError(description: "\(message) in \(sql.prefix(120))")
            }
            statement = made
            // Queries with a variable number of placeholders would grow this without end.
            if statements.count > 80 { statements.values.forEach { sqlite3_finalize($0) }; statements = [:] }
            statements[sql] = made
        }
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let text as String: sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case let number as Int: sqlite3_bind_int64(statement, index, Int64(number))
            case let number as Double: sqlite3_bind_double(statement, index, number)
            case let flag as Bool: sqlite3_bind_int64(statement, index, flag ? 1 : 0)
            default: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    func run(_ sql: String, _ values: [Any?] = []) throws {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare(sql, values)
        defer { sqlite3_reset(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else { throw DatabaseError(description: "\(message) in \(sql.prefix(120))") }
    }

    func rows(_ sql: String, _ values: [Any?] = []) throws -> [Row] {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare(sql, values)
        defer { sqlite3_reset(statement) }
        var out: [Row] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return out }
            guard result == SQLITE_ROW else { throw DatabaseError(description: "\(message) in \(sql.prefix(120))") }
            var row: Row = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(statement, column))
                // JavaScript numbers can have been stored as REAL and are whole all the same.
                // The one that is not is a rating with a half star in it.
                case SQLITE_FLOAT:
                    let number = sqlite3_column_double(statement, column)
                    if let whole = Int(exactly: number) { row[name] = whole } else { row[name] = number }
                case SQLITE_TEXT: row[name] = String(cString: sqlite3_column_text(statement, column))
                default: break
                }
            }
            out.append(row)
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        if depth > 0 { return try body() }
        try run("BEGIN IMMEDIATE")
        depth += 1
        defer { depth -= 1 }
        do {
            let value = try body()
            try run("COMMIT")
            return value
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    func columns(_ table: String) throws -> [String: Bool] {
        try rows("PRAGMA table_info(\(table))").reduce(into: [:]) { $0[$1["name"] as! String] = ($1["notnull"] as? Int) == 1 }
    }

    func count(_ table: String) throws -> Int {
        guard try !rows("SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?", [table]).isEmpty else { return 0 }
        return try rows("SELECT count(*) AS n FROM \(table)").first?["n"] as? Int ?? 0
    }
}
