import Foundation
import SQLite3

// One row per minute: this Mac's CPU (20 s average), RAM, die temperature, fan and 1-minute load.
// The app is the only writer on a Mac (WAL, one connection). `command-center --dump [hours]` reads it back.
struct TelemetryRow {
    var ts: Int64
    var cpu: Double?, ram: Double?, tempC: Double?, fanRPM: Double?, load1: Double?
    var fanOn: Bool?
}

final class TelemetryDB {
    private var db: OpaquePointer?

    static var defaultPath: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("command-center/telemetry.db").path
    }

    init?(path: String = TelemetryDB.defaultPath, readOnly: Bool = false) {
        if !readOnly {
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        }
        let flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        sqlite3_busy_timeout(db, 3000)
        if !readOnly {
            exec("PRAGMA journal_mode=WAL")
            exec("""
            CREATE TABLE IF NOT EXISTS samples (
              ts INTEGER PRIMARY KEY, cpu REAL, ram REAL, temp_c REAL, fan_rpm REAL, fan_on INTEGER, load1 REAL)
            """)
        }
    }
    deinit { sqlite3_close(db) }

    @discardableResult private func exec(_ sql: String) -> Bool { sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK }

    private func bind(_ st: OpaquePointer?, _ i: Int32, _ v: Double?) {
        if let v { sqlite3_bind_double(st, i, v) } else { sqlite3_bind_null(st, i) }
    }

    @discardableResult func insert(_ r: TelemetryRow) -> Bool {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO samples (ts,cpu,ram,temp_c,fan_rpm,fan_on,load1) VALUES (?,?,?,?,?,?,?)", -1, &st, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, r.ts)
        bind(st, 2, r.cpu); bind(st, 3, r.ram); bind(st, 4, r.tempC); bind(st, 5, r.fanRPM)
        if let on = r.fanOn { sqlite3_bind_int(st, 6, on ? 1 : 0) } else { sqlite3_bind_null(st, 6) }
        bind(st, 7, r.load1)
        return sqlite3_step(st) == SQLITE_DONE
    }

    // Deletes rows older than `days`; returns how many went.
    @discardableResult func prune(now: Date = Date(), days: Int = 90) -> Int {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM samples WHERE ts < ?", -1, &st, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, retentionCutoff(now: now, days: days))
        guard sqlite3_step(st) == SQLITE_DONE else { return 0 }
        return Int(sqlite3_changes(db))
    }

    func rows(since: Int64) -> [TelemetryRow] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT ts,cpu,ram,temp_c,fan_rpm,fan_on,load1 FROM samples WHERE ts >= ? ORDER BY ts", -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, since)
        func d(_ i: Int32) -> Double? { sqlite3_column_type(st, i) == SQLITE_NULL ? nil : sqlite3_column_double(st, i) }
        var out: [TelemetryRow] = []
        while sqlite3_step(st) == SQLITE_ROW {
            let on: Bool? = sqlite3_column_type(st, 5) == SQLITE_NULL ? nil : sqlite3_column_int(st, 5) != 0
            out.append(TelemetryRow(ts: sqlite3_column_int64(st, 0), cpu: d(1), ram: d(2), tempC: d(3), fanRPM: d(4), load1: d(6), fanOn: on))
        }
        return out
    }

    func count() -> Int {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM samples", -1, &st, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(st) }
        return sqlite3_step(st) == SQLITE_ROW ? Int(sqlite3_column_int64(st, 0)) : 0
    }
}

// `command-center --dump [hours]`: the last N hours (default 24), one line per minute.
func dumpTelemetry(hours: Int) {
    guard let db = TelemetryDB(readOnly: true) else {
        FileHandle.standardError.write(Data("no telemetry db at \(TelemetryDB.defaultPath)\n".utf8)); return
    }
    let rows = db.rows(since: Int64(Date().timeIntervalSince1970) - Int64(hours) * 3600)
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
    func n(_ v: Double?, _ fmt: String) -> String { v.map { String(format: fmt, $0) } ?? "--" }
    print("# \(rows.count) rows, last \(hours) h, \(TelemetryDB.defaultPath)")
    print("# time              cpu%  ram%  temp_c  fan_rpm  fan   load1")
    for r in rows {
        let fan = r.fanOn.map { $0 ? "on " : "off" } ?? "n/a"
        print("\(f.string(from: Date(timeIntervalSince1970: Double(r.ts))))  \(n(r.cpu, "%5.1f"))  \(n(r.ram, "%4.1f"))  \(n(r.tempC, "%6.1f"))  \(n(r.fanRPM, "%7.0f"))  \(fan)  \(n(r.load1, "%5.2f"))")
    }
}
