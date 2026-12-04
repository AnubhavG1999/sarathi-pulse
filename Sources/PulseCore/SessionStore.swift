import Foundation
import SQLite3

/// Read-only SQLite access to state.db. Not thread-safe: owned by `SnapshotLoader`.
public final class SessionStore {
    private let url: URL
    private var db: OpaquePointer?
    private var columns: Set<String> = []
    public private(set) var degraded = false
    private var stamps: (db: FileStamp?, wal: FileStamp?)?
    private var lastQuery: Date?
    private var lastHeavyQuery: Date?
    static let heavyGap: TimeInterval = 10
    private var cached: DBData?
    private var lastSize: Int64 = 0
    private var lastInode: UInt64 = 0
    private var openedImmutable = false
    private var lastMtime: TimeInterval = 0
    private var generation = 0

    public init(url: URL) { self.url = url }
    deinit { if let db { sqlite3_close(db) } }

    /// Both sidecars must exist for a non-immutable open; with only one, SQLite could create the other inside ~/.hermes.
    var hasSidecars: Bool {
        FileManager.default.fileExists(atPath: url.path + "-wal") && FileManager.default.fileExists(atPath: url.path + "-shm")
    }

    private func close() {
        if let db { sqlite3_close(db) }
        db = nil; columns = []; stamps = nil; cached = nil; lastHeavyQuery = nil
    }

    private func openDB(immutable: Bool) -> Int32 {
        let enc = url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
        let uri = "file:\(enc)?mode=ro" + (immutable ? "&immutable=1" : "")
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
        if rc != SQLITE_OK { if let handle { sqlite3_close(handle) }; return rc }
        sqlite3_busy_timeout(handle, 250)
        db = handle
        return SQLITE_OK
    }

    /// Opens (with the immutable fallback) and loads the column set. Returns nil on success, else a Source result.
    private func ensureOpen() -> Source<DBData>? {
        guard let st = FileStamp.of(url) else { close(); return .noData }
        if db != nil, st.inode != lastInode || st.size < lastSize { close() }
        // An immutable connection never sees later writes: reopen when the file changed or wal/shm appeared.
        if db != nil, openedImmutable, st.mtime != lastMtime || hasSidecars { close() }
        lastInode = st.inode; lastSize = st.size; lastMtime = st.mtime
        if db != nil { return nil }
        degraded = false
        // Without -wal/-shm, a plain read-only open could create them (a write into ~/.hermes): open immutable.
        openedImmutable = !hasSidecars
        var err: Int32? = { let rc = openDB(immutable: openedImmutable); return rc == SQLITE_OK ? loadColumns() : rc }()
        if let e = err, (e & 0xff) == SQLITE_CANTOPEN {
            close(); degraded = true
            let rc = openDB(immutable: true)
            err = rc == SQLITE_OK ? loadColumns() : rc
        }
        if let e = err { close(); return .error("sqlite error \(e)") }
        if columns.isEmpty { close(); return .noData }
        return nil
    }

    /// Fills `columns`. Returns an sqlite error code on failure (and closes), nil on success.
    private func loadColumns() -> Int32? {
        guard let db else { return SQLITE_ERROR }
        var stmt: OpaquePointer?
        var rc = sqlite3_prepare_v2(db, "PRAGMA table_info(sessions)", -1, &stmt, nil)
        guard rc == SQLITE_OK else { return rc }
        defer { sqlite3_finalize(stmt) }
        var cols: Set<String> = []
        while true {
            rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW, let p = sqlite3_column_text(stmt, 1) { cols.insert(String(cString: p)) } else { break }
        }
        if rc != SQLITE_DONE { return rc }
        columns = cols
        return nil
    }

    private func col(_ name: String) -> String { columns.contains(name) ? name : "NULL" }

    private struct Row { var cells: [Cell] }
    private enum Cell { case null, num(Double), text(String) }

    private func query(_ sql: String, _ bind: [Double]) -> (rows: [[Cell]], rc: Int32) {
        guard let db else { return ([], SQLITE_MISUSE) }
        var stmt: OpaquePointer?
        var rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK else { return ([], rc) }
        defer { sqlite3_finalize(stmt) }
        for (i, b) in bind.enumerated() { sqlite3_bind_double(stmt, Int32(i + 1), b) }
        var out: [[Cell]] = []
        while true {
            rc = sqlite3_step(stmt)
            guard rc == SQLITE_ROW else { break }
            var cells: [Cell] = []
            for i in 0..<sqlite3_column_count(stmt) {
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_NULL: cells.append(.null)
                case SQLITE_INTEGER, SQLITE_FLOAT: cells.append(.num(sqlite3_column_double(stmt, i)))
                default:
                    if let p = sqlite3_column_text(stmt, i) { cells.append(.text(String(cString: p))) } else { cells.append(.null) }
                }
            }
            out.append(cells)
        }
        return (out, rc == SQLITE_DONE ? SQLITE_OK : rc)
    }

    private func num(_ c: Cell) -> Double? {
        switch c { case .num(let d): d; case .text(let s): Double(s); case .null: nil }
    }
    private func text(_ c: Cell) -> String? {
        switch c { case .text(let s): s; case .num(let d): String(d); case .null: nil }
    }
    private func ts(_ c: Cell) -> Date? { num(c).flatMap(dateFromEpoch) }

    public func read(now: Date, calendar: Calendar = .current, force: Bool = false) -> Source<DBData> {
        if let early = ensureOpen() { return early }
        let st = (db: FileStamp.of(url), wal: FileStamp.of(URL(fileURLWithPath: url.path + "-wal")))
        if !force, var c = cached, let s = stamps, s.db == st.db, s.wal == st.wal,
           let lq = lastQuery, now.timeIntervalSince(lq) >= 0, now.timeIntervalSince(lq) < 300 {
            c.live = c.live.filter { now.timeIntervalSince($0.lastActivity) <= 90 }
            return .ok(c)
        }
        let dayStart = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -6, to: now) ?? now)

        let liveSQL = """
        SELECT \(col("id")),\(col("source")),\(col("started_at")),\(col("last_activity_at")),\(col("last_activity_description")),\(col("model")),\(col("parent_session_id")) \
        FROM sessions WHERE \(col("last_activity_at")) >= ?1 AND (\(col("ended_at")) IS NULL OR \(col("ended_at")) = 0) \
        ORDER BY \(col("last_activity_at")) DESC LIMIT 20
        """
        let live = query(liveSQL, [now.timeIntervalSince1970 - 90])
        if let e = fatal(live.rc) { return e }

        let liveSessions: [LiveSession] = live.rows.compactMap { r in
            guard r.count == 7, let id = text(r[0]), let last = ts(r[3]) else { return nil }
            let source = Sanitizer.safeSource(text(r[1]) ?? "")
            return LiveSession(id: id, source: source, startedAt: ts(r[2]) ?? last, lastActivity: last,
                               activity: Sanitizer.safeLabel(text(r[4])), isSubagent: source == "subagent", model: text(r[5]))
        }.filter { now.timeIntervalSince($0.lastActivity) <= 90 }

        // The whole-table spend scan runs at most once per `heavyGap`; in between only the small live query runs.
        if !force, var c = cached, let lh = lastHeavyQuery, now.timeIntervalSince(lh) >= 0, now.timeIntervalSince(lh) < Self.heavyGap {
            c.live = liveSessions
            cached = c; stamps = st; lastQuery = now
            return .ok(c)
        }

        let spendSQL = """
        SELECT \(col("started_at")), COALESCE(\(col("actual_cost_usd")), \(col("estimated_cost_usd")), 0), \(col("input_tokens")), \(col("output_tokens")), \(col("cache_read_tokens")), \(col("cache_write_tokens")), \(col("id")) \
        FROM sessions
        """
        let spend = query(spendSQL, [])
        if let e = fatal(spend.rc) { return e }

        let latest = query("SELECT \(col("model")), \(col("last_activity_at")) FROM sessions ORDER BY \(col("last_activity_at")) DESC LIMIT 1", [])
        if let e = fatal(latest.rc) { return e }

        var costs: [SessionCost] = []
        costs.reserveCapacity(spend.rows.count)
        let rows: [SpendRow] = spend.rows.compactMap { r in
            guard r.count == 7, let started = ts(r[0]) else { return nil }
            if let id = text(r[6]) { costs.append(SessionCost(id: id, startedAt: started, cost: num(r[1]) ?? 0,
                                         tokens: TokenTotals(input: num(r[2]) ?? 0, output: num(r[3]) ?? 0, cacheRead: num(r[4]) ?? 0, cacheWrite: num(r[5]) ?? 0))) }
            guard started >= dayStart else { return nil }
            return SpendRow(startedAt: started, cost: num(r[1]) ?? 0,
                            tokens: TokenTotals(input: num(r[2]) ?? 0, output: num(r[3]) ?? 0, cacheRead: num(r[4]) ?? 0, cacheWrite: num(r[5]) ?? 0))
        }
        let l = latest.rows.first
        generation += 1
        let data = DBData(live: liveSessions, spendRows: rows, sessionCosts: costs, latestModel: l.flatMap { text($0[0]) },
                          lastActivity: l.flatMap { ts($0[1]) }, degraded: degraded, generation: generation)
        cached = data; stamps = st; lastQuery = now; lastHeavyQuery = now
        return .ok(data)
    }

    private func fatal(_ rc: Int32) -> Source<DBData>? {
        guard rc != SQLITE_OK else { return nil }
        let base = rc & 0xff
        if base == SQLITE_BUSY || base == SQLITE_LOCKED { return .error("database busy") }
        close()  // corrupt / notadb / ioerr / anything else: reopen next time
        return .error("sqlite error \(rc)")
    }
}
