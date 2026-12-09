import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum DatabaseError: LocalizedError {
    case open(String)
    case prepare(String)
    case step(String)

    var errorDescription: String? {
        switch self {
        case .open(let message): return "Could not open the local database: \(message)"
        case .prepare(let message): return "Database query failed: \(message)"
        case .step(let message): return "Database write failed: \(message)"
        }
    }
}

enum SQLValue {
    case text(String)
    case int(Int)
    case double(Double)
    case data(Data)
    case null
}

/// Thin SQLite wrapper used for projects, providers and chat history.
/// Deliberately small: statements are prepared with bound parameters only.
final class Database {
    private var handle: OpaquePointer?

    init(path: String) throws {
        var pointer: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &pointer, flags, nil) == SQLITE_OK, let pointer else {
            let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(pointer)
            throw DatabaseError.open(message)
        }
        handle = pointer
        sqlite3_busy_timeout(pointer, 3000)
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA foreign_keys = ON;")
        try migrate()
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    private func migrate() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS projects (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            kind TEXT NOT NULL,
            bookmark BLOB,
            path_hint TEXT,
            cloud_json TEXT,
            created_at REAL NOT NULL,
            opened_at REAL NOT NULL,
            pinned INTEGER NOT NULL DEFAULT 0,
            color_index INTEGER NOT NULL DEFAULT 0,
            internal_path TEXT
        );
        """)
        try execute("""
        CREATE TABLE IF NOT EXISTS providers (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            format TEXT NOT NULL,
            base_url TEXT NOT NULL,
            model TEXT NOT NULL,
            temperature REAL NOT NULL,
            max_tokens INTEGER NOT NULL,
            context_limit INTEGER NOT NULL,
            extra_headers TEXT NOT NULL,
            created_at REAL NOT NULL,
            last_checked_at REAL,
            last_status TEXT,
            client_identity TEXT NOT NULL DEFAULT 'mobileIDE',
            user_agent TEXT NOT NULL DEFAULT ''
        );
        """)
        try execute("""
        CREATE TABLE IF NOT EXISTS conversations (
            id TEXT PRIMARY KEY,
            project_id TEXT,
            title TEXT NOT NULL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        """)
        try execute("""
        CREATE TABLE IF NOT EXISTS messages (
            id TEXT PRIMARY KEY,
            conversation_id TEXT NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            tool_calls TEXT NOT NULL DEFAULT '[]',
            tool_call_id TEXT,
            created_at REAL NOT NULL,
            provider_name TEXT,
            model_name TEXT,
            input_tokens INTEGER,
            output_tokens INTEGER,
            is_error INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY(conversation_id) REFERENCES conversations(id) ON DELETE CASCADE
        );
        """)
        try execute("CREATE INDEX IF NOT EXISTS idx_messages_conversation ON messages(conversation_id, created_at);")
        // Additive migrations for databases created by earlier builds.
        try? execute("ALTER TABLE providers ADD COLUMN cost_input REAL NOT NULL DEFAULT 0;")
        try? execute("ALTER TABLE providers ADD COLUMN cost_output REAL NOT NULL DEFAULT 0;")
        try? execute("ALTER TABLE projects ADD COLUMN internal_path TEXT;")
        try? execute("ALTER TABLE providers ADD COLUMN client_identity TEXT NOT NULL DEFAULT 'mobileIDE';")
        try? execute("ALTER TABLE providers ADD COLUMN user_agent TEXT NOT NULL DEFAULT '';")
        try execute("""
        CREATE TABLE IF NOT EXISTS settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """)
    }

    func execute(_ sql: String) throws {
        guard let handle else { throw DatabaseError.open("Database is closed") }
        var errorPointer: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &errorPointer) != SQLITE_OK {
            let message = errorPointer.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(errorPointer)
            throw DatabaseError.step(message)
        }
    }

    func run(_ sql: String, _ values: [SQLValue] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw DatabaseError.step(lastErrorMessage())
        }
        // Drain any rows so the statement completes cleanly.
        while sqlite3_step(statement) == SQLITE_ROW {}
    }

    func rows(_ sql: String, _ values: [SQLValue] = []) throws -> [[String: SQLValue]] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var output: [[String: SQLValue]] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                output.append(readRow(statement))
            } else if result == SQLITE_DONE {
                break
            } else {
                throw DatabaseError.step(lastErrorMessage())
            }
        }
        return output
    }

    private func prepare(_ sql: String, _ values: [SQLValue]) throws -> OpaquePointer {
        guard let handle else { throw DatabaseError.open("Database is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(lastErrorMessage())
        }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case .text(let text):
                sqlite3_bind_text(statement, position, text, -1, SQLITE_TRANSIENT)
            case .int(let int):
                sqlite3_bind_int64(statement, position, Int64(int))
            case .double(let double):
                sqlite3_bind_double(statement, position, double)
            case .data(let data):
                data.withUnsafeBytes { buffer in
                    guard let base = buffer.baseAddress else {
                        sqlite3_bind_null(statement, position)
                        return
                    }
                    sqlite3_bind_blob(statement, position, base, Int32(data.count), SQLITE_TRANSIENT)
                }
            case .null:
                sqlite3_bind_null(statement, position)
            }
        }
        return statement
    }

    private func readRow(_ statement: OpaquePointer) -> [String: SQLValue] {
        var row: [String: SQLValue] = [:]
        for index in 0..<sqlite3_column_count(statement) {
            guard let namePointer = sqlite3_column_name(statement, index) else { continue }
            let name = String(cString: namePointer)
            switch sqlite3_column_type(statement, index) {
            case SQLITE_INTEGER:
                row[name] = .int(Int(sqlite3_column_int64(statement, index)))
            case SQLITE_FLOAT:
                row[name] = .double(sqlite3_column_double(statement, index))
            case SQLITE_TEXT:
                if let text = sqlite3_column_text(statement, index) {
                    row[name] = .text(String(cString: text))
                } else {
                    row[name] = .null
                }
            case SQLITE_BLOB:
                if let bytes = sqlite3_column_blob(statement, index) {
                    let count = Int(sqlite3_column_bytes(statement, index))
                    row[name] = .data(Data(bytes: bytes, count: count))
                } else {
                    row[name] = .data(Data())
                }
            default:
                row[name] = .null
            }
        }
        return row
    }

    private func lastErrorMessage() -> String {
        guard let handle else { return "Database is closed" }
        return String(cString: sqlite3_errmsg(handle))
    }

    /// Merges the WAL into the main database file so a file copy is complete.
    func checkpoint() throws {
        try execute("PRAGMA wal_checkpoint(TRUNCATE);")
    }

    /// Copies another SQLite file over this database using SQLite's own backup
    /// API. Safe while the app is running: readers see a consistent snapshot.
    func restore(from path: String) throws {
        guard let handle else { throw DatabaseError.open("Database is closed") }

        // Work on a private copy with a rollback journal. A database left in WAL
        // mode references a `-wal` file that a backup archive does not contain,
        // and SQLite cannot create it when opening read-only.
        let working = FileManager.default.temporaryDirectory
            .appendingPathComponent("restore-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: working.path + suffix)
            }
        }
        do {
            try FileManager.default.copyItem(atPath: path, toPath: working.path)
        } catch {
            throw DatabaseError.open("Could not read the backup database.")
        }
        Self.makeJournalSafe(at: working.path)

        var source: OpaquePointer?
        guard sqlite3_open_v2(working.path, &source, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let source else {
            if let source { sqlite3_close(source) }
            throw DatabaseError.open("Could not open the backup database.")
        }
        defer { sqlite3_close(source) }

        guard let backup = sqlite3_backup_init(handle, "main", source, "main") else {
            throw DatabaseError.step(lastErrorMessage())
        }
        let result = sqlite3_backup_step(backup, -1)
        sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE else {
            throw DatabaseError.step(lastErrorMessage())
        }
        // The snapshot may predate newer columns; migrate it in place.
        try migrate()
    }

    /// Converts a database file to rollback-journal mode in place so it is
    /// self-contained and can be opened read-only.
    static func makeJournalSafe(at path: String) {
        var connection: OpaquePointer?
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let connection else {
            if let connection { sqlite3_close(connection) }
            return
        }
        sqlite3_exec(connection, "PRAGMA journal_mode=DELETE;", nil, nil, nil)
        sqlite3_close(connection)
    }
}

// MARK: - Row helpers

extension Dictionary where Key == String, Value == SQLValue {
    func string(_ key: String) -> String? {
        if case .text(let value) = self[key] { return value }
        return nil
    }

    func int(_ key: String) -> Int? {
        if case .int(let value) = self[key] { return value }
        if case .double(let value) = self[key] { return Int(value) }
        return nil
    }

    func double(_ key: String) -> Double? {
        if case .double(let value) = self[key] { return value }
        if case .int(let value) = self[key] { return Double(value) }
        return nil
    }

    func data(_ key: String) -> Data? {
        if case .data(let value) = self[key] { return value }
        return nil
    }
}
