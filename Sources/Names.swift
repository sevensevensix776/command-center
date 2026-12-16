import Foundation

// Friendly process names. The rules come from the snapshot's nameRules (the server owns them); this
// applies them to this Mac's own processes the same way: first match wins, "=x" is an exact name, a %d in the
// name is the number of processes grouped under it, helpers fold under their app, no match passes through.
func friendlyName(_ raw: String, _ procs: Int, _ rules: [NameRule]) -> String {
    let l = raw.lowercased()
    for r in rules {
        let m = r.match.lowercased()
        let hit = m.hasPrefix("=") ? l == String(m.dropFirst()) : l.contains(m)
        if hit {
            guard r.name.contains("%d") else { return r.name }
            var s = r.name.replacingOccurrences(of: "%d", with: String(procs))
            if procs == 1 { s = s.replacingOccurrences(of: "1 sessions", with: "1 session").replacingOccurrences(of: "1 processes", with: "1 process") }
            return s
        }
    }
    return raw
}

func groupLocal(_ raw: [LocalProc], _ rules: [NameRule]) -> [LocalProc] {
    var counts: [String: Int] = [:]
    for p in raw { counts[friendlyName(p.name, 1, rules), default: 0] += max(p.procs, 1) }
    var out: [LocalProc] = []
    for p in raw {
        let n = friendlyName(p.name, counts[friendlyName(p.name, 1, rules)] ?? 1, rules)
        if let i = out.firstIndex(where: { $0.name == n }) {
            out[i].cpu += p.cpu; out[i].rssGB += p.rssGB; out[i].procs += p.procs
            if !out[i].raw.contains(p.name) { out[i].raw += ", " + p.name }
        } else {
            out.append(LocalProc(name: n, cpu: p.cpu, rssGB: p.rssGB, procs: p.procs, raw: p.name))
        }
    }
    return out
}
