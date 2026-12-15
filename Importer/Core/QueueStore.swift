import Foundation
import SQLite3

struct Counts: Sendable {
    var total = 0
    var pending = 0
    var good = 0
    var tls = 0
    var waiting = 0
    var done: Int { total - pending }
}

struct Envelope: Sendable {
    let id: Int
    let report: Check
}

private struct DatabaseFailure: LocalizedError {
    let errorDescription: String?
    init(_ db: OpaquePointer?) {
        errorDescription = db.map { String(cString: sqlite3_errmsg($0)) } ?? "Ошибка SQLite"
    }
}

private final class Connection {
    let db: OpaquePointer
    init(_ file: URL) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(file.path, &handle) == SQLITE_OK, let handle else {
            let error = DatabaseFailure(handle)
            sqlite3_close(handle)
            throw error
        }
        db = handle
    }
    deinit { sqlite3_close(db) }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw DatabaseFailure(db) }
    }

    func statement(
        _ sql: String, _ values: [String] = [],
        row: (OpaquePointer) throws -> Void = { _ in }
    ) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw DatabaseFailure(db)
        }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in values.enumerated() {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt, Int32(i + 1), value, -1, transient) == SQLITE_OK else {
                throw DatabaseFailure(db)
            }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return
            case SQLITE_ROW: try row(stmt)
            default: throw DatabaseFailure(db)
            }
        }
    }

    func transaction(_ work: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try work()
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
}

actor QueueStore {
    private let sql: Connection
    private var cache: Counts?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(file: URL) throws {
        let sql = try Connection(file)
        try sql.exec(
            """
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=FULL;
            CREATE TABLE IF NOT EXISTS station(
                uuid TEXT PRIMARY KEY, source TEXT NOT NULL, report TEXT,
                good INTEGER DEFAULT 0, tls INTEGER DEFAULT 0);
            CREATE INDEX IF NOT EXISTS pending ON station(uuid) WHERE report IS NULL;
            CREATE TABLE IF NOT EXISTS outbox(
                id INTEGER PRIMARY KEY AUTOINCREMENT, uuid TEXT UNIQUE, body TEXT NOT NULL);
            """)
        self.sql = sql
    }

    func counts() throws -> Counts {
        if let cache { return cache }
        var c = Counts()
        try sql.statement(
            """
            SELECT count(*),sum(report IS NULL),sum(good),sum(tls),(SELECT count(*) FROM outbox)
            FROM station
            """
        ) { stmt in
            c.total = Int(sqlite3_column_int(stmt, 0))
            c.pending = Int(sqlite3_column_int(stmt, 1))
            c.good = Int(sqlite3_column_int(stmt, 2))
            c.tls = Int(sqlite3_column_int(stmt, 3))
            c.waiting = Int(sqlite3_column_int(stmt, 4))
        }
        cache = c
        return c
    }

    // Only replace the active snapshot after the complete download has decoded.
    // Unacknowledged results have an independent lifetime.
    func replace(_ data: Data) throws {
        let stations = try decoder.decode([Station].self, from: data)
        guard !stations.isEmpty, stations.count < 100_000 else { throw URLError(.badServerResponse) }
        try sql.transaction {
            try sql.exec("DELETE FROM station")
            for station in stations {
                try Task.checkCancellation()
                guard UUID(uuidString: station.stationuuid) != nil else {
                    throw URLError(.cannotParseResponse)
                }
                let json = String(decoding: try encoder.encode(station), as: UTF8.self)
                try sql.statement(
                    "INSERT OR IGNORE INTO station(uuid,source) VALUES(?,?)",
                    [station.stationuuid.lowercased(), json])
            }
            try Task.checkCancellation()
        }
        cache = nil
    }

    func retryFailures() throws {
        try sql.exec("UPDATE station SET report=NULL,tls=0 WHERE good=0 AND report IS NOT NULL")
        cache = nil
    }

    func next(after cursor: String, limit: Int = 100) throws -> [Station] {
        var result: [Station] = []
        try sql.statement(
            "SELECT source FROM station WHERE report IS NULL AND uuid>? ORDER BY uuid LIMIT ?",
            [cursor, String(limit)]
        ) { stmt in
            result.append(try decoder.decode(Station.self, from: Self.data(stmt, 0)))
        }
        return result
    }

    private static func data(_ stmt: OpaquePointer, _ column: Int32) -> Data {
        Data(bytes: sqlite3_column_blob(stmt, column), count: Int(sqlite3_column_bytes(stmt, column)))
    }

    @discardableResult
    func finish(_ report: Check) throws -> Counts {
        let json = String(decoding: try encoder.encode(report), as: UTF8.self)
        let id = report.stationuuid.lowercased()
        let tls = report.attempts.contains(where: \.sslFailure)
        var c = try counts()
        try sql.transaction {
            try sql.statement(
                "UPDATE station SET report=?,good=?,tls=? WHERE uuid=? AND report IS NULL",
                [json, report.ios_playable ? "1" : "0", tls ? "1" : "0", id])
            guard sqlite3_changes(sql.db) == 1 else { return }
            try sql.statement("DELETE FROM outbox WHERE uuid=?", [id])
            if sqlite3_changes(sql.db) == 0 { c.waiting += 1 }
            try sql.statement("INSERT INTO outbox(uuid,body) VALUES(?,?)", [id, json])
            c.pending -= 1
            if report.ios_playable { c.good += 1 }
            if tls { c.tls += 1 }
        }
        cache = c
        return c
    }

    func batch() throws -> [Envelope] {
        var rows: [Envelope] = []
        var bytes = 2
        try sql.statement("SELECT id,body FROM outbox ORDER BY id LIMIT 50") { stmt in
            let data = Self.data(stmt, 1)
            bytes += data.count + 1
            guard bytes < 1_000_000 else { return }
            rows.append(
                Envelope(
                    id: Int(sqlite3_column_int64(stmt, 0)),
                    report: try decoder.decode(Check.self, from: data)))
        }
        return rows
    }

    func acknowledge(_ batch: [Envelope]) throws {
        guard !batch.isEmpty else { return }
        // A recheck may have superseded a result while the request was in flight.
        let ids = batch.map { String($0.id) }.joined(separator: ",")
        try sql.exec("DELETE FROM outbox WHERE id IN (\(ids))")
        cache?.waiting -= Int(sqlite3_changes(sql.db))
    }

    func export(to file: URL) throws {
        try Data().write(to: file, options: .atomic)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try sql.statement("SELECT report FROM station WHERE report IS NOT NULL") { stmt in
            try Task.checkCancellation()
            var line = Self.data(stmt, 0)
            line.append(10)
            try handle.write(contentsOf: line)
        }
    }
}
