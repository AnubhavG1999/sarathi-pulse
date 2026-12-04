import Foundation
import SQLite3
@testable import PulseCore

let T0: TimeInterval = 1_790_000_000
let now0 = Date(timeIntervalSince1970: T0)

enum Fx {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let root = repo.appendingPathComponent("fixtures/hermes")
    static let plan = repo.appendingPathComponent("fixtures/hermes-plan")
    static let fallback = repo.appendingPathComponent("fixtures/hermes-fallback")
    static let variants = repo.appendingPathComponent("fixtures/variants")
    static func variant(_ n: String) -> URL { variants.appendingPathComponent(n) }
}

func utcCal() -> Calendar {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c
}
func nyCal() -> Calendar {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c
}

func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

/// Executes SQL (possibly multi-statement) against a file db; WAL mode on request.
@discardableResult
func execSQL(_ db: OpaquePointer?, _ sql: String) -> Int32 { sqlite3_exec(db, sql, nil, nil, nil) }

func makeDB(sqlFile: URL, in dir: URL, wal: Bool = true) -> URL {
    let path = dir.appendingPathComponent("state.db")
    var db: OpaquePointer?
    sqlite3_open(path.path, &db)
    if wal { execSQL(db, "PRAGMA journal_mode=WAL;") }
    execSQL(db, (try? String(contentsOf: sqlFile, encoding: .utf8)) ?? "")
    sqlite3_close(db)
    return path
}

func openWriter(_ path: URL) -> OpaquePointer? {
    var db: OpaquePointer?
    sqlite3_open(path.path, &db)
    return db
}

func write(_ s: String, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? s.write(to: url, atomically: true, encoding: .utf8)
}
