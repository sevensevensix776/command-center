import Foundation

// Compiled with Rules.swift and Telemetry.swift by Tests/run.sh. Each check names the failure it catches.
var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL \(what)") } else { print("ok   \(what)") } }

// RPM -> on: a Mac mini idles at ~1900 rpm (on); 0 and nil (no fan) are not on.
check(fanIsOn(1925), "1925 rpm is on")
check(!fanIsOn(0), "0 rpm is off")
check(!fanIsOn(nil), "no reading (no fan) is off")
check(fanLevel(0, min: 1000, max: 4000) == .off, "0 rpm is off")
check(fanLevel(1003, min: 1000, max: 4000) == .low, "idle 1003 rpm is low")
check(fanLevel(2500, min: 1000, max: 4000) == .medium, "halfway is medium")
check(fanLevel(3900, min: 1000, max: 4000) == .high, "near max is high")
check(fanLevel(2000, min: nil, max: nil) == .low, "no min/max falls back to 1200-4500")

// One sentinel channel (-9201) must not drag the mean down.
check(meanDieTemp([50, 52, -9201.07]) == 51, "sentinel -9201 dropped from the die mean")
check(meanDieTemp([-9201, 0]) == nil, "only bad channels gives nil, not a number")

// Retention: a row 91 days old is pruned, one 89 days old stays, the newest stays.
let path = NSTemporaryDirectory() + "cc-test-\(getpid()).db"
defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
let now = Date()
if let db = TelemetryDB(path: path) {
    let day = Int64(86_400)
    let t = Int64(now.timeIntervalSince1970)
    db.insert(TelemetryRow(ts: t - 91 * day, cpu: 1, ram: 1, tempC: 40, fanRPM: 0, load1: 1, fanOn: false))
    db.insert(TelemetryRow(ts: t - 89 * day, cpu: 1, ram: 1, tempC: 41, fanRPM: 1900, load1: 1, fanOn: true))
    db.insert(TelemetryRow(ts: minuteKey(now), cpu: 2, ram: 2, tempC: 42, fanRPM: nil, load1: 2, fanOn: nil))
    check(db.count() == 3, "three rows inserted")
    check(db.prune(now: now, days: 90) == 1, "prune removes exactly the 91-day row")
    check(db.count() == 2, "two rows remain")
    let r = db.rows(since: 0)
    check(r.count == 2 && r[0].fanOn == true && r[1].fanOn == nil && r[1].fanRPM == nil, "NULL fan round-trips as nil (no-fan Mac)")
    check(db.insert(TelemetryRow(ts: minuteKey(now), cpu: 9, ram: 2, tempC: 42, fanRPM: nil, load1: 2, fanOn: nil)) && db.count() == 2, "same minute replaces, never duplicates")
} else { check(false, "open db") }

// A blocked Codex says when it works again; after that time it must not still read as blocked.
let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: now)!
func ms(_ hours: Double) -> Int64 { Int64((noon.timeIntervalSince1970 + hours * 3600) * 1000) }
let late = CodexBlocked(reason: "5-hour limit", since: ms(0), clearsBy: ms(5), exact: false)
check(codexBlockedText(late, now: noon) == "Blocked: 5-hour limit. Works again by 5:00 PM", "an estimate says 'by'")
check(codexBlockedText(CodexBlocked(reason: "5-hour limit", since: ms(0), clearsBy: ms(5), exact: true), now: noon).hasSuffix("at 5:00 PM"), "a known reset says 'at'")
check(!codexBlockedText(late, now: noon.addingTimeInterval(6 * 3600)).contains("Blocked"), "past the reset it no longer says blocked")

// The snapshot contract: docs/snapshot.example.json decodes, with every section the example documents.
let exampleData = FileManager.default.contents(atPath: "docs/snapshot.example.json") ?? Data()
do {
    let s = try JSONDecoder().decode(Snapshot.self, from: exampleData)
    check(s.machines.map { $0.name } == ["mini", "laptop", "server"], "example: three machines in order")
    check(s.claude.weekly?.pct == 58 && s.claude.history?.count == 13, "example: claude weekly and history")
    check(s.sessions?.count == 3 && s.sessions?[0].terminal == "tab-1", "example: sessions with the default terminal key")
    check(s.sessions?[2].pin == true && s.sessions?[2].terminal == "", "example: pinned session with no terminal")
    check(s.agent?.quota?.first?.remainingPct == 64, "example: agent section under the default key")
    check(s.deploys?.items.count == 2 && s.models?.machine == "mini" && s.parity?.ok == true, "example: deploys, models, parity")
} catch { check(false, "example snapshot decodes: \(error)") }

// The output of tools/snapshot (pinned by its Go test) decodes with the app's decoder: the reference implementation
// and the app agree on the contract. An unreachable machine keeps its error and has no numbers.
let producedData = FileManager.default.contents(atPath: "tools/snapshot/testdata/snapshot.golden.json") ?? Data()
do {
    let s = try JSONDecoder().decode(Snapshot.self, from: producedData)
    check(s.machines.map { $0.name } == ["this", "down"], "tools/snapshot: machines in config order")
    let up = s.machines[0], down = s.machines[1]
    check(up.reachable && up.cpuPct == 18 && up.memUsedPct == 28.6 && up.load?.count == 3 && up.top?.first?.name == "Xcode" && up.diskFreeGB != nil && up.uptimeS != nil, "tools/snapshot: a reachable machine decodes with its numbers")
    check(!down.reachable && down.error != nil && down.cpuPct == nil && down.top == nil, "tools/snapshot: an unreachable machine has an error and no numbers")
    check(s.claude.weekly?.pct == 58 && s.claude.asOf != nil, "tools/snapshot: the usage fragment lands in claude")
} catch { check(false, "tools/snapshot output decodes: \(error)") }

// An empty snapshot is valid: absent sections stay nil (the UI hides them), they are not errors.
do {
    let s = try JSONDecoder().decode(Snapshot.self, from: Data("{}".utf8))
    check(s.machines.isEmpty && s.sessions == nil && s.deploys == nil && s.models == nil && s.agent == nil && s.claude.isEmpty, "empty snapshot decodes, sections absent")
} catch { check(false, "empty snapshot decodes: \(error)") }

// Config: empty and missing files give defaults; a partial threshold keeps the other bound.
let empty = Config()
check(empty.refresh == 30 && empty.resolvedSource(env: [:]) == Config.defaultSource, "empty config: 30 s and the default source")
check(Config.load(path: "/nonexistent/config.json").machines == nil, "missing config file gives defaults")
let partial = try! JSONDecoder().decode(Config.self, from: Data(#"{"thresholds":{"swap":{"warn":2}},"refreshSeconds":1}"#.utf8))
check(partial.threshold("swap") == Threshold(warn: 2, bad: 8), "partial threshold keeps the default bad bound")
check(levelHigh("swap", 3, partial) == .warn && levelHigh("swap", 3, empty) == .ok, "a lowered swap warn level changes the level")
check(partial.refresh == 5, "refresh is floored at 5 s")
check(empty.resolvedSource(env: ["CC_HOST": "h:1"]) == "http://h:1/command-center", "CC_HOST overrides the source")
check(partial.resolvedSource(env: [:], defaultsHost: "d:2") == "http://d:2/command-center", "defaults host overrides the source")

// This Mac: CC_ME wins, then config, then a hostname match, else the first machine.
let ids = ["mini", "laptop"]
check(Fleet.me(env: ["CC_ME": "laptop"], host: "x", config: empty, ids: ids) == "laptop", "CC_ME names this Mac")
check(Fleet.me(env: [:], host: "My-Mini.local", config: empty, ids: ids) == "mini", "hostname match names this Mac")
check(Fleet.me(env: [:], host: "unrelated", config: empty, ids: ids) == "mini", "no match falls back to the first machine")
check(Fleet.resolveMe(env: [:], host: "unrelated", config: empty, ids: ids).guessed, "fallback is flagged as a guess")
check(!Fleet.resolveMe(env: [:], host: "My-Mini.local", config: empty, ids: ids).guessed, "hostname match is not a guess")

// Session open command: placeholders fill, a pin uses its own template, none means not clickable.
let sess = try! JSONDecoder().decode(Session.self, from: Data(#"{"name":"a b","pin":true,"cwd":"/w"}"#.utf8))
let oc = try! JSONDecoder().decode(Config.self, from: Data(#"{"sessionOpenCommand":["open-tab","{name}","{cwd}"],"pinOpenCommand":["drive","{name}"]}"#.utf8))
check(Actions.command(for: sess, oc) == ["drive", "a b"], "pinned session uses pinOpenCommand")
check(Actions.command(for: sess, empty) == nil, "no command configured: session is not clickable")
exit(failed == 0 ? 0 : 1)
