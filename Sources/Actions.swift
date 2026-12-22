import Foundation
import AppKit

enum Actions {
    // The argv for opening a session: pinOpenCommand for a pinned one when set, else sessionOpenCommand. nil = not clickable.
    static func command(for s: Session, _ c: Config = Config.shared) -> [String]? {
        let t = (s.pin ? c.pinOpenCommand : nil) ?? c.sessionOpenCommand
        guard let t = t, !t.isEmpty else { return nil }
        let subs = ["{name}": s.name, "{pin}": s.pin ? "1" : "0", "{cwd}": s.cwd, "{terminal}": s.terminal, "{machine}": s.machine]
        var argv = t.map { a in subs.reduce(a) { $0.replacingOccurrences(of: $1.key, with: $1.value) } }
        argv[0] = NSString(string: argv[0]).expandingTildeInPath
        return argv
    }
    static func canOpen(_ s: Session) -> Bool { command(for: s) != nil }

    static func open(_ s: Session) {
        guard let argv = command(for: s) else { return }
        let p = Process()
        if argv[0].contains("/") {
            p.executableURL = URL(fileURLWithPath: argv[0])
            p.arguments = Array(argv.dropFirst())
        } else {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = argv
        }
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}
// "Blocked: 5-hour limit. Works again by 9:47 PM". After that time nothing has proved it works, so it says "should".
func codexBlockedText(_ b: CodexBlocked, now: Date = Date()) -> String {
    let f = DateFormatter(); f.dateFormat = "h:mm a"
    let clears = Date(timeIntervalSince1970: Double(b.clearsBy) / 1000)
    if clears <= now { return "Hit the \(b.reason). Should work again; not used since." }
    if clears.timeIntervalSince(now) > 20 * 3600 { f.dateFormat = "EEE h:mm a" }
    return "Blocked: \(b.reason). Works again \(b.exact ?? false ? "at" : "by") \(f.string(from: clears))"
}
func ageText(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    if s < 90 { return "\(s)s" }
    if s < 5400 { return "\(s / 60)m" }
    return "\(s / 3600)h \(s % 3600 / 60)m"
}
func idleText(_ min: Int) -> String {
    if min < 1 { return "now" }
    if min < 90 { return "\(min)m" }
    return "\(min / 60)h"
}
func resetText(_ ms: Int64?) -> String {
    guard let ms = ms, ms > 0 else { return "" }
    let d = Date(timeIntervalSince1970: Double(ms) / 1000)
    let left = d.timeIntervalSinceNow
    if left <= 0 { return "new window" }
    let f = DateFormatter()
    f.dateFormat = left < 20 * 3600 ? "h:mm a" : "EEE h:mm a"
    return "resets " + f.string(from: d)
}
