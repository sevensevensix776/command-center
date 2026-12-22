import SwiftUI

let weekSeconds: Double = 7 * 24 * 3600

// "resets Wed 8 AM · in 4d 18h". nil when the reset time is unknown.
func resetLine(_ ms: Int64?) -> String? {
    guard let ms = ms, ms > 0 else { return nil }
    let d = Date(timeIntervalSince1970: Double(ms) / 1000)
    let left = d.timeIntervalSinceNow
    if left <= 0 { return "reset due" }
    let f = DateFormatter()
    f.dateFormat = Calendar.current.component(.minute, from: d) == 0 ? "EEE h a" : "EEE h:mm a"
    let days = Int(left) / 86400, hours = Int(left) % 86400 / 3600, mins = Int(left) % 3600 / 60
    let inText = days > 0 ? "\(days)d \(hours)h" : hours > 0 ? "\(hours)h \(mins)m" : "\(mins)m"
    return "resets \(f.string(from: d)) · in \(inText)"
}

// "read 8h 2m ago" for a number over 30 minutes old, else nil.
func oldReading(_ ms: Int64?) -> String? {
    guard let ms = ms, ms > 0 else { return nil }
    let age = Date().timeIntervalSince1970 - Double(ms) / 1000
    return age > 1800 ? "read \(ageText(age)) ago" : nil
}

// A weekly usage row: label and percent, a thin bar with a tick at the elapsed share of the week (so 17% used at
// 40% elapsed reads as on pace), and the reset time under it.
struct UsageBar: View {
    let label: String
    let window: Window
    var readAt: Int64? = nil  // when the number was read; shown once it is over 30 minutes old
    var body: some View {
        let elapsed: Double? = (window.resetsAt ?? 0) > 0
            ? min(max(1 - (Double(window.resetsAt!) / 1000 - Date().timeIntervalSince1970) / weekSeconds, 0), 1) : nil
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.system(size: 12))
                if let a = oldReading(readAt) { Text(a).font(.system(size: 10)).foregroundColor(.secondary) }
                Spacer()
                Text(pctText(window.pct)).font(.system(size: 12, weight: .bold)).monospacedDigit()
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.tint).frame(height: 6)
                    Capsule().fill(levelForUsage(window.pct) == .ok ? Theme.accent : color(levelForUsage(window.pct)))
                        .frame(width: max(g.size.width * CGFloat(min(window.pct, 100) / 100), 4), height: 6)
                    if let e = elapsed {
                        Rectangle().fill(Theme.header).frame(width: 1.5, height: 11)
                            .offset(x: g.size.width * CGFloat(e) - 0.75)
                    }
                }
            }.frame(height: 11)
            if let r = resetLine(window.resetsAt) {
                Text(r).font(.system(size: 10)).foregroundColor(.secondary)
            }
            if let e = elapsed {
                Text(paceLine(used: window.pct, elapsed: e)).font(.system(size: 10)).foregroundColor(.secondary)
            }
        }
    }
}

// Says in words what the tick on a usage bar means: the tick is how much of the week has gone by.
// "On pace: 19% used, 18% of the week gone". Ahead = more than 10 points over the tick (may run out early).
func paceLine(used: Double, elapsed: Double) -> String {
    let gone = Int((elapsed * 100).rounded()), u = Int(used.rounded())
    let verdict = used > elapsed * 100 + 10 ? "Ahead of pace, may run out" : used < elapsed * 100 - 10 ? "Room to spare" : "On pace"
    return "\(verdict) · used \(u)%, \(gone)% of the week gone"
}

// The weekly percent over the last 7 days from the route (agent-usage-bar's history log), day names on the x-axis.
struct WeekChart: View {
    let points: [HistPoint]
    var body: some View {
        let now = Date().timeIntervalSince1970 * 1000
        let start = now - weekSeconds * 1000
        let top = max(25, ceil((points.map { $0.pct }.max() ?? 25) / 25) * 25)
        VStack(spacing: 2) {
            GeometryReader { g in
                let pts: [CGPoint] = points.map { p in
                    CGPoint(x: g.size.width * CGFloat((Double(p.t) - start) / (now - start)),
                            y: g.size.height * (1 - CGFloat(p.pct / top)))
                }
                ZStack {
                    ForEach(1..<7, id: \.self) { i in
                        Rectangle().fill(Theme.tint).frame(width: 1).position(x: g.size.width * CGFloat(i) / 7, y: g.size.height / 2)
                            .frame(height: g.size.height)
                    }
                    if pts.count >= 2 {
                        Path { p in
                            p.move(to: CGPoint(x: pts[0].x, y: g.size.height))
                            pts.forEach { p.addLine(to: $0) }
                            p.addLine(to: CGPoint(x: g.size.width, y: pts.last!.y))
                            p.addLine(to: CGPoint(x: g.size.width, y: g.size.height))
                            p.closeSubpath()
                        }.fill(Theme.sparkFill)
                        Path { p in
                            p.move(to: pts[0]); pts.dropFirst().forEach { p.addLine(to: $0) }
                            p.addLine(to: CGPoint(x: g.size.width, y: pts.last!.y))
                        }.stroke(Theme.accent, lineWidth: 1.5)
                    } else {
                        Text("No history yet").font(.system(size: 10)).foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }.frame(height: 44)
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let d = Date(timeIntervalSince1970: start / 1000 + Double(i) * 86400 + 43200)
                    Text(dayName(d)).font(.system(size: 9)).foregroundColor(.secondary).frame(maxWidth: .infinity)
                }
            }
        }
    }
    func dayName(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEE"; return f.string(from: d)
    }
}

// The extra agent, laid out like Claude and Codex: the Gemini weekly limit as a bar of % USED (100 minus remaining) with the
// elapsed-week tick and the reset time; "Claude and GPT models" only when below 100% remaining. Under it, in smaller
// text, prompts today and last active. No dot: nothing here is a health reading. Orange only when rate-limited.
struct AgentBlock: View {
    let n: AgentUsage
    var name: String { Config.shared.label("agent", "Agent") }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(bars, id: \.group) { q in
                UsageBar(label: "\(name) weekly" + (bars.count > 1 ? " · \(q.group)" : ""),
                         window: Window(pct: max(0, 100 - q.remainingPct), resetsAt: q.resetsAt > 0 ? q.resetsAt : nil))
            }
            if bars.isEmpty {
                Text(n.quotaError.map { "\(name) limits: \($0)" } ?? "\(name) limits: not read yet").font(.system(size: 11)).foregroundColor(.secondary)
            }
            if let t5 = n.tokens5h, let t7 = n.tokens7d {
                Text("5h: \(tokText(t5)) tok · 7d: \(tokText(t7)) tok" + asOf).font(.system(size: 10)).foregroundColor(.secondary)
                if let h = n.lastLimitHit {
                    Text("limit last hit at 5h \(tokText(h.tokens5h)) · 7d \(tokText(h.tokens7d))").font(.system(size: 10)).foregroundColor(.secondary)
                }
            }
            HStack(spacing: 6) {
                Text(activity).font(.system(size: 10)).foregroundColor(.secondary)
                Spacer()
                if n.rateLimited ?? false { Text("rate-limited").font(.system(size: 11, weight: .bold)).foregroundColor(color(.warn)) }
            }
        }
    }
    func tokText(_ v: Int64) -> String {
        let d = Double(v)
        if d >= 1e9 { return String(format: "%.1fB", d / 1e9) }
        if d >= 1e6 { return String(format: "%.1fM", d / 1e6) }
        if d >= 1e3 { return String(format: "%.0fK", d / 1e3) }
        return "\(v)"
    }
    var asOf: String {
        guard let ms = n.ledgerAsOf, ms > 0 else { return "" }
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return " (as of " + f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000)) + ")"
    }
    // Weekly windows: Gemini always; any other group only when something is used.
    var bars: [AgentQuota] {
        (n.quota ?? []).filter { $0.window == "weekly" && ($0.group.hasPrefix("Gemini") || $0.remainingPct < 100) }
    }
    var activity: String {
        if let e = n.error { return "\(name) prompts: \(e)" }
        let last = (n.lastActiveMs ?? 0) > 0
            ? "last active " + ageText(Date().timeIntervalSince(Date(timeIntervalSince1970: Double(n.lastActiveMs!) / 1000))).replacingOccurrences(of: "m", with: " min").replacingOccurrences(of: "h ", with: " h ") + " ago"
            : "never active"
        return "\(n.promptsToday ?? 0) prompts today · \(last)"
    }
}
