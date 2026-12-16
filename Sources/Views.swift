import SwiftUI

func color(_ l: Level) -> Color {
    switch l {
    case .ok: return Color(red: 0.20, green: 0.66, blue: 0.33)
    case .warn: return Color.orange
    case .bad: return Color.red
    case .unknown: return Color.gray
    }
}

struct SectionHeader: View {
    let text: String
    var note: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundColor(Theme.header)
            if let n = note { Text(n).font(.system(size: 9)).foregroundColor(.secondary.opacity(0.8)) }
        }.padding(.top, 10)
    }
}

struct Ring: View {
    let pct: Double?       // 0...100 used
    let level: Level
    let label: String
    let value: String
    let size: CGFloat
    var sub: String? = nil   // small second line under the label, e.g. "resets 6:40 PM"
    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().inset(by: size * 0.055).stroke(Theme.tint, lineWidth: size * 0.11)
                Circle().inset(by: size * 0.055).trim(from: 0, to: CGFloat(min(max((pct ?? 0) / 100, 0), 1)))
                    .stroke((level == .ok || level == .unknown) ? Theme.accent : color(level), style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(value).font(.system(size: size * 0.24, weight: .bold)).monospacedDigit()
            }.frame(width: size, height: size)
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundColor(.primary).lineLimit(1).fixedSize()
            if let s = sub, !s.isEmpty { Text(s).font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1).fixedSize() }
        }
    }
}

// Area sparkline of the 5-hour percent, last ~2 hours of polls.
struct Spark: View {
    let points: [HistoryPoint]
    var ceiling: Double? = nil
    var floor: Double = 0
    var empty = "Needs two polls (30 s apart); collecting"
    var body: some View {
        GeometryReader { g in
            let ys = points.map { $0.pct }
            let hi = ceiling ?? max(ys.max() ?? 10, 10)
            let n = max(points.count - 1, 1)
            let pts: [CGPoint] = points.enumerated().map { i, p in
                CGPoint(x: g.size.width * CGFloat(i) / CGFloat(n), y: g.size.height * (1 - CGFloat(min(max((p.pct - floor) / max(hi - floor, 1), 0), 1))))
            }
            ZStack {
                if pts.count >= 2 {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: g.size.height))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: pts.last!.x, y: g.size.height))
                        p.closeSubpath()
                    }.fill(Theme.sparkFill)
                    Path { p in p.move(to: pts[0]); pts.dropFirst().forEach { p.addLine(to: $0) } }
                        .stroke(Theme.accent, lineWidth: 1.5)
                } else {
                    Text(empty).font(.system(size: 10)).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }.frame(height: 34)
    }
}

struct Row: View {
    let level: Level
    let label: String
    let value: String
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color(level)).frame(width: 7, height: 7)
            Text(label).font(.system(size: 12))
            Spacer()
            Text(value).font(.system(size: 12, weight: .bold)).monospacedDigit()
        }
    }
}

struct SessionRowView: View {
    let s: Session
    @State private var hover = false
    var body: some View {
        HStack(spacing: 7) {
            HStack(spacing: 7) {
                Circle().fill(color(s.alive ? (s.status == "busy" ? .ok : .unknown) : .bad)).frame(width: 7, height: 7)
                Text(s.name).font(.system(size: 12)).lineLimit(1)
                Spacer()
                Text("\(s.machine) · \(s.terminal.isEmpty ? Config.shared.label("noTerminal", "no terminal") : s.terminal) · \(idleText(s.idleMin))")
                    .font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
            }
            .padding(.vertical, 2).padding(.horizontal, 4)
            .background(hover ? Theme.tint : Color.clear).cornerRadius(4)
            .contentShape(Rectangle())
            .opacity(s.idleMin > 60 ? 0.5 : 1) // idle over an hour: dimmed
        }
        .onTapGesture { Actions.open(s) }.onHover { hover = Actions.canOpen(s) && $0 }
    }
}

func pctText(_ p: Double?) -> String { p.map { String(format: "%.0f%%", $0) } ?? "--" }

// The menu bar title: three stacked mini cells like Stats (CC, RAM, SSD), drawn into one image
// because a MenuBarExtra label cannot stack text itself.
// Menu bar title in Stats' stacked look: a tiny label over a medium value. This app replaces Stats on this Mac, so
// it shows this Mac's CPU, RAM, SSD and network live, then Claude weekly usage and the remote Macs by name.
struct TitleCell: View {
    let label: String; let value: String; let level: Level
    var suffix: String? = nil
    var body: some View {
        VStack(spacing: -1) {
            Text(label).font(.system(size: 8, weight: .regular)).foregroundColor(ink.opacity(0.75))
            HStack(spacing: 1) {
                Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit().frame(minWidth: 34)
                    .foregroundColor(level == .ok || level == .unknown ? ink : color(level))
                if let s = suffix { Text(s).font(.system(size: 8, weight: .medium)).foregroundColor(color(.warn)) }
            }
        }
    }
}

// Up and down rates on two lines with red and blue dots, as Stats draws them.
struct NetCell: View {
    let up: Double; let down: Double
    var body: some View {
        HStack(spacing: 3) {
            VStack(spacing: 4) {
                Circle().fill(Color.red).frame(width: 5, height: 5)
                Circle().fill(Color.blue).frame(width: 5, height: 5)
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text(rateText(up)).font(.system(size: 9, weight: .medium)).monospacedDigit()
                Text(rateText(down)).font(.system(size: 9, weight: .medium)).monospacedDigit()
            }.foregroundColor(ink).frame(minWidth: 52, alignment: .trailing)
        }
    }
}


struct RemoteSpec { var label: String; var value: String; var level: Level }

// Remote Macs by name, one rule for all: a cell only when the Mac is in warning (orange or red) or unreachable (off).
func remoteCells(_ s: Snapshot?, me: String) -> [RemoteSpec] {
    var out: [RemoteSpec] = []
    for m in (s?.machines ?? []) where m.name != me && Fleet.ids.contains(m.name) {
        let spec: RemoteSpec
        if !m.reachable || m.memFreePct == nil {
            spec = RemoteSpec(label: Fleet.label(m.name).uppercased(), value: "off", level: .bad)
        } else {
            let used = 100 - m.memFreePct!
            spec = RemoteSpec(label: Fleet.label(m.name).uppercased(), value: "\(Int(used.rounded()))%", level: levelForRAM(used))
        }
        if spec.level == .warn || spec.level == .bad { out.append(spec) }
    }
    return out
}

func pct0(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))%" } ?? "--" }

struct TitleView: View {
    @ObservedObject var store: Store
    @ObservedObject var local: Local
    var body: some View {
        let s = store.snapshot
        let weekly = s?.claude.weekly?.pct, five = s?.claude.fiveHour?.pct
        HStack(spacing: 8) {
            LighthouseGlyph(size: 15).foregroundColor(ink).padding(.trailing, 2)
            // Weekly only; the 5-hour number shows (orange) only at 70% or more.
            TitleCell(label: "CC", value: pct0(weekly), level: levelForUsage(weekly),
                      suffix: (five ?? 0) >= 70 ? "\(Int(five!.rounded()))" : nil)
            TitleCell(label: "CPU", value: pct0(local.cpu), level: levelForCPU(local.cpu))
            TempTitleCell(temp: local.temp, fanRPM: local.fanRPM, fanMin: local.fanMinRPM, fanMax: local.fanMaxRPM)
            TitleCell(label: "RAM", value: pct0(local.ram), level: levelForRAM(local.ram))
            TitleCell(label: "SSD", value: pct0(local.ssd), level: levelForSSD(local.ssd))
            // Room for a sessions or inbox cell here later.
            DeployTitleCell(store: store)
            ForEach(Array(remoteCells(s, me: thisMachineName()).enumerated()), id: \.offset) { _, c in
                TitleCell(label: c.label, value: c.value, level: c.level)
            }
        }
        .opacity(store.stale && store.snapshot != nil ? 0.45 : 1)
    }
}

// Ink follows the colorScheme of the status button the title lives in, so a wallpaper-tinted bar is handled by macOS.
var ink: Color { Color.primary }


// "DEPLOY ⟳ stack-api 3:12" while a deploy runs (orange past 10 minutes, red when the last one failed). Nothing when idle.
struct DeployTitleCell: View {
    @ObservedObject var store: Store
    var body: some View {
        let items = store.snapshot?.deploys?.items ?? []
        let failed = items.first { $0.state == "failed" }
        let running = items.filter { $0.state == "running" }
        if failed != nil || !running.isEmpty {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                if let f = failed, running.isEmpty {
                    TitleCell(label: "DEPLOY", value: "\(f.service) failed", level: .bad)
                } else if let r = running.first {
                    let secs = Int(max(0, Date().timeIntervalSince(Date(timeIntervalSince1970: Double(r.startedMs) / 1000))))
                    TitleCell(label: "DEPLOY", value: "⟳ \(r.service) \(secs / 60):" + String(format: "%02d", secs % 60) + (running.count > 1 ? " +\(running.count - 1)" : ""),
                              level: failed != nil ? .bad : (secs > 600 ? .warn : .unknown))
                }
            }
        }
    }
}


// "TEMP 52°" with a small fan glyph when a fan is spinning. The RPM is in the hover text and the Local panel.
// Nothing when the Mac exposes no die sensor.
struct TempTitleCell: View {
    let temp: Double?; let fanRPM: Double?; var fanMin: Double? = nil; var fanMax: Double? = nil
    var body: some View {
        if let t = temp {
            VStack(spacing: -1) {
                Text("TEMP").font(.system(size: 8, weight: .regular)).foregroundColor(ink.opacity(0.75))
                HStack(spacing: 2) {
                    Text("\(Int(fahrenheit(t).rounded()))°").font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundColor(levelForTemp(t) == .ok ? ink : color(levelForTemp(t)))
                    if fanIsOn(fanRPM) { FanGlyph(level: fanLevel(fanRPM, min: fanMin, max: fanMax)) }
                }.frame(minWidth: 34)
            }
            .help(fanRPM.map { fanIsOn($0) ? "Fan \(fanLevel($0, min: fanMin, max: fanMax).label), \(Int($0)) rpm" : "Fan off" } ?? "No fan")
        }
    }
}

// The fan glyph shows the speed step: low = one small fan, medium = a bigger one, high = a bigger one in amber.
// Static on purpose: a spinning glyph would redraw the menu bar every frame.
struct FanGlyph: View {
    let level: FanLevel
    var body: some View {
        switch level {
        case .off: EmptyView()
        case .low: Image(systemName: "fan").font(.system(size: 7)).foregroundColor(ink.opacity(0.6))
        case .medium: Image(systemName: "fan.fill").font(.system(size: 9)).foregroundColor(ink.opacity(0.85))
        case .high: Image(systemName: "fan.fill").font(.system(size: 10, weight: .bold)).foregroundColor(.orange)
        }
    }
}
