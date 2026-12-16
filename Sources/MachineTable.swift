import SwiftUI

// Compact side-by-side comparison, one column per configured machine. This Mac's column uses its live local numbers and is marked
// "this Mac"; a remote column uses the route's latest reading; an unreachable Mac is "off".
struct MachineTable: View {
    let machines: [Machine]
    @ObservedObject var local: Local
    let rules: [NameRule]
    var select: (String) -> Void = { _ in }
    let me = thisMachineName()
    var base: [String] { Fleet.ids }
    // This Mac first; then a Mac in warning (so the problem is on the left); then the rest in fixed order.
    var order: [String] {
        let rest = base.filter { $0 != me }
        let bad = rest.filter { !reasons($0).isEmpty }
        return base.contains(me) ? [me] + bad + rest.filter { !bad.contains($0) } : bad + rest.filter { !bad.contains($0) }
    }
    // Why a Mac is in warning, for the header hover: "RAM 81%, Swap 4.0 GB".
    func reasons(_ n: String) -> [String] {
        let labels = ["CPU", "RAM", "Swap", "SSD"]
        let cs = cells(n)
        var out: [String] = []
        for (i, label) in labels.enumerated() where i < cs.count {
            let c = cs[i]
            if c.level == .warn || c.level == .bad { out.append(label + " " + c.text + (label == "Swap" ? " GB" : "")) }
        }
        return out
    }

    struct Cell { var text: String; var level: Level = .unknown; var help: String? = nil }

    func cells(_ name: String) -> [Cell] {
        if name == me {
            let top = groupLocal(local.rawTop, rules).sorted { $0.rssGB > $1.rssGB }.first
            return [
                Cell(text: pct0(local.cpu), level: levelForCPU(local.cpu)),
                Cell(text: pct0(local.ram), level: levelForRAM(local.ram)),
                Cell(text: local.swapUsedGB.map { String(format: "%.1f", $0) } ?? "--", level: levelForSwap(local.swapUsedGB)),
                Cell(text: pct0(local.ssd), level: levelForSSD(local.ssd)),
                Cell(text: uptimeText(local.uptimeS)),
                Cell(text: short(top?.name), help: top?.raw),
            ]
        }
        guard let m = machines.first(where: { $0.name == name }) else { return Array(repeating: Cell(text: "--"), count: 6) }
        if !m.reachable { return [Cell(text: "off", level: .bad)] + Array(repeating: Cell(text: ""), count: 5) }
        let top = m.top?.first
        return [
            Cell(text: pct0(m.cpuPct), level: levelForCPU(m.cpuPct)),
            Cell(text: pct0(m.memUsedPct ?? m.memFreePct.map { 100 - $0 }), level: levelForRAM(m.usedPct)),
            Cell(text: m.swapGB.map { String(format: "%.1f", $0) } ?? "--", level: levelForSwap(m.swapGB)),
            Cell(text: pct0(m.diskUsedPct), level: levelForSSD(m.diskUsedPct)),
            Cell(text: m.uptimeS.map { uptimeText(Double($0)) } ?? "--"),
            Cell(text: short(top?.name), help: top?.raw),
        ]
    }

    func textColor(_ l: Level) -> Color { l == .warn ? color(.warn) : l == .bad ? color(.bad) : Color.primary }

    var body: some View {
        let rows = ["CPU", "RAM", "Swap", "SSD", "Uptime", "Top"]
        let cols = order.map { cells($0) }
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 3) {
            GridRow {
                Text("")
                ForEach(order, id: \.self) { n in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Fleet.label(n).uppercased()).font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.header)
                        Text(n == me ? "this Mac" : " ").font(.system(size: 8)).foregroundColor(Theme.accentText)
                    }.frame(width: 84, alignment: .leading).contentShape(Rectangle()).onTapGesture { select(n) }.help(reasons(n).isEmpty ? "Open \(Fleet.label(n))" : reasons(n).joined(separator: ", "))
                }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { i, label in
                GridRow {
                    Text(label).font(.system(size: 10)).foregroundColor(.secondary).frame(width: 40, alignment: .leading)
                    ForEach(Array(order.enumerated()), id: \.offset) { j, _ in
                        let c = cols[j][i]
                        Text(c.text).font(.system(size: 11, weight: c.level == .warn || c.level == .bad ? .bold : .medium))
                            .monospacedDigit().foregroundColor(textColor(c.level)).lineLimit(1).truncationMode(.tail)
                            .frame(width: 84, alignment: .leading).help(c.help ?? "")
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// "Claude Code (12 sessions)" -> "Claude Code": the count is in the hover and the Top processes list.
func short(_ name: String?) -> String {
    guard let n = name else { return "--" }
    if let i = n.range(of: " (") { return String(n[..<i.lowerBound]) }
    return n
}
