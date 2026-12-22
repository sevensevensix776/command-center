import SwiftUI

// The popover: a tab bar under the title. Overview is the default; one tab per machine; Sessions. The last tab is kept.

struct PopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct HKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// Height follows the content up to a maximum; past that it scrolls. A shot renders flat (ImageRenderer draws no ScrollView).
struct AdaptiveScroll<C: View>: View {
    let maxHeight: CGFloat
    let flat: Bool
    @ViewBuilder var content: C
    @State private var h: CGFloat = 1
    var body: some View {
        if flat { content } else {
            ScrollView {
                content.background(GeometryReader { g in Color.clear.preference(key: HKey.self, value: g.size.height) })
            }
            .onPreferenceChange(HKey.self) { h = $0 }
            .frame(height: min(max(h, 1), maxHeight))
        }
    }
}

struct PopoverView: View {
    @ObservedObject var store: Store
    @ObservedObject var local: Local
    let me = thisMachineName()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                LighthouseGlyph(size: 18).foregroundColor(Theme.accent)
                Text("Command Center").font(.system(size: 15, weight: .bold))
            }
            tabBar
            if store.snapshot != nil && Fleet.meIsGuess() {
                Text("No machine is named as this Mac, so \"\(Fleet.label(me))\" is used. Set thisMachine in \(Config.path).")
                    .font(.system(size: 10, weight: .semibold)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if store.stale && store.fetchedAt != nil {
                Text(staleText).font(.system(size: 10, weight: .semibold)).foregroundColor(.orange)
            }
            AdaptiveScroll(maxHeight: 520, flat: store.shot) {
                VStack(alignment: .leading, spacing: 5) { tabBody }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(store.stale && store.tab != "overview" ? 0.55 : 1)
            }
            Divider().padding(.top, 6)
            footer
        }
        .padding(16).frame(width: 340).background(Theme.paper)
        .background(keys)
        .background(GeometryReader { g in Color.clear.preference(key: PopKey.self, value: g.size.height) })
        .onPreferenceChange(PopKey.self) { store.popoverHeight = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Theme.paper)
    }

    var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(store.tabs, id: \.id) { t in
                let on = store.tab == t.id
                VStack(spacing: 2) {
                    Text(t.label + (t.id == me ? " •" : "")).font(.system(size: 11, weight: on ? .semibold : .regular))
                        .foregroundColor(on ? Theme.accentText : .secondary)
                    Rectangle().fill(on ? Theme.accent : Color.clear).frame(height: 2)
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
                .onTapGesture { store.tab = t.id }
            }
        }.padding(.top, 2)
    }

    var staleText: String {
        let age = store.fetchedAt.map { ageText(Date().timeIntervalSince($0)) }
        let why = store.lastError.map { " (\($0))" } ?? ""
        return age.map { "Endpoint not answering. Last snapshot \($0) ago\(why)" } ?? "No snapshot yet\(why)"
    }

    // No snapshot at all: say which source failed and where the config is (once), then show what this Mac reads by itself.
    @ViewBuilder var noSnapshot: some View {
        let configFound = FileManager.default.fileExists(atPath: Config.path)
        Text(store.lastError == nil ? "Waiting for the first snapshot" : "No snapshot yet")
            .font(.system(size: 12, weight: .semibold)).foregroundColor(.orange).padding(.top, 6)
        if let e = store.lastError { Text(e).font(.system(size: 11)).foregroundColor(.secondary) }
        Text("Source: \(store.source)").font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        Text("Config: \(Config.path)" + (configFound ? "" : " (not found; defaults in use)")).font(.system(size: 10, design: .monospaced))
            .foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        Text("Press R to retry.").font(.system(size: 10)).foregroundColor(.secondary)
        SectionHeader(text: "This Mac")
        Row(level: levelForCPU(local.cpu), label: "CPU", value: pct0(local.cpu))
        Row(level: levelForRAM(local.ram), label: "RAM used", value: pct0(local.ram))
        Row(level: levelForSwap(local.swapUsedGB), label: "Swap", value: local.swapUsedGB.map { String(format: "%.1f GB", $0) } ?? "--")
        Row(level: levelForSSD(local.ssd), label: "SSD used", value: pct0(local.ssd) + (local.ssdFreeGB.map { String(format: "  (%.0f GB free)", $0) } ?? ""))
        Row(level: .unknown, label: "Uptime", value: uptimeText(local.uptimeS))
        if let t = local.temp { Row(level: levelForTemp(t), label: "CPU temperature", value: String(format: "%.0f °F", fahrenheit(t))) }
    }

    @ViewBuilder var tabBody: some View {
        switch store.tab {
        case "sessions" where store.snapshot?.sessions != nil: sessionsTab
        case let t where Fleet.ids.contains(t) && store.tabs.contains { $0.id == t }: MacTab(name: t, store: store, local: local)
        default: overview
        }
    }

    // MARK: overview
    @ViewBuilder var overview: some View {
        if let s = store.snapshot {
            let c = s.claude
            HStack(alignment: .center, spacing: 18) {
                Spacer()
                if !c.isEmpty {
                    Ring(pct: c.fiveHour?.pct, level: levelForUsage(c.fiveHour?.pct), label: "Claude 5-hour", value: pctText(c.fiveHour?.pct), size: 72, sub: resetText(c.fiveHour?.resetsAt))
                    Ring(pct: c.weekly?.pct, level: levelForUsage(c.weekly?.pct), label: "Claude weekly", value: pctText(c.weekly?.pct), size: 72, sub: resetText(c.weekly?.resetsAt))
                }
                if local.ram != nil { Ring(pct: local.ram, level: levelForRAM(local.ram), label: "This Mac RAM", value: pct0(local.ram), size: 72, sub: " ") }
                Spacer()
            }.padding(.top, 6)
            SectionHeader(text: "Machines", note: ageNote(s.machines.first?.asOf))
            if let e = s.machinesError { Row(level: .bad, label: "Machines", value: "error"); Text(e).font(.system(size: 10)).foregroundColor(.secondary) }
            MachineTable(machines: s.machines, local: local, rules: s.nameRules ?? [], select: { store.tab = $0 })
            if let mm = s.models, mm.error == nil, !mm.items.isEmpty {
                let t = mm.totalGB ?? mm.items.reduce(0) { $0 + $1.sizeGB }
                HStack(spacing: 6) {
                    Text("Local AI").font(.system(size: 10)).foregroundColor(.secondary).frame(width: 40, alignment: .leading)
                    Text("\(modelCount(mm.items.count)) · \(String(format: "%.0f", t)) GB").font(.system(size: 11, weight: t > 60 ? .bold : .medium))
                        .foregroundColor(t > 60 ? color(.warn) : Color.primary)
                }
            }
            if let d = s.deploys, !d.items.isEmpty { deploysBlock(d) }
            else if let e = s.deploys?.error { Text("Deploys: \(e)").font(.system(size: 10)).foregroundColor(.secondary) }
            if !c.isEmpty || c.error != nil || c.codex != nil || c.codexError != nil || c.codexBlocked != nil || s.agent != nil {
                SectionHeader(text: "Usage", note: "| = even pace for today" + (ageNote(c.asOf).map { " · " + $0 } ?? ""))
            }
            if let e = c.error { Text("Claude usage: \(e)").font(.system(size: 11)).foregroundColor(.secondary) }
            else if let w = c.weekly { UsageBar(label: "Claude weekly", window: w) }
            if let b = c.codexBlocked {
                if let w = b.weekly { UsageBar(label: "Codex weekly", window: w, readAt: b.asOf).padding(.top, 4) }
                else { Text("Codex").font(.system(size: 12)).padding(.top, 4) }
                Text(codexBlockedText(b)).font(.system(size: 11, weight: .bold)).foregroundColor(color(.warn))
            } else if let x = c.codex?.weekly { UsageBar(label: "Codex weekly", window: x, readAt: c.codex?.asOf).padding(.top, 4) }
            else if let e = c.codexError { Text("Codex: \(e)").font(.system(size: 11)).foregroundColor(.secondary) }
            if let n = s.agent { AgentBlock(n: n).padding(.top, 4) }
            if c.history != nil || c.historyError != nil {
                SectionHeader(text: "Claude weekly, last 7 days")
                if let e = c.historyError { Text("History: \(e)").font(.system(size: 11)).foregroundColor(.secondary) }
                else { WeekChart(points: c.history ?? []) }
            }
        } else {
            noSnapshot
        }
    }

    @ViewBuilder func deploysBlock(_ d: DeploysSection) -> some View {
        SectionHeader(text: "Deploys", note: ageNote(d.asOf))
        ForEach(d.items) { it in
            let lvl: Level = it.state == "failed" ? .bad : it.state == "running" ? (elapsedMin(it) > 10 ? .warn : .unknown) : .ok
            HStack(spacing: 7) {
                Circle().fill(color(lvl)).frame(width: 7, height: 7)
                Text(it.service).font(.system(size: 12))
                Text(it.sha).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                Spacer()
                Text("\(it.state == "running" ? "running" : it.state) · started \(ageText(Date().timeIntervalSince(Date(timeIntervalSince1970: Double(it.startedMs) / 1000)))) ago")
                    .font(.system(size: 10)).foregroundColor(lvl == .bad ? color(.bad) : lvl == .warn ? color(.warn) : .secondary)
            }
        }
    }
    func elapsedMin(_ it: DeployItem) -> Double { Date().timeIntervalSince(Date(timeIntervalSince1970: Double(it.startedMs) / 1000)) / 60 }

    // MARK: sessions
    @ViewBuilder var sessionsTab: some View {
        if let s = store.snapshot {
            let sessions = s.sessions ?? []
            SectionHeader(text: "Sessions  " + sessionCounts(sessions))
            if let e = s.sessionsError { Row(level: .bad, label: "Sessions", value: "error"); Text(e).font(.system(size: 10)).foregroundColor(.secondary) }
            else if let p = s.parity {
                Row(level: p.error != nil ? .unknown : (p.ok ? .ok : .warn), label: Config.shared.label("parity", "Parity"), value: p.error != nil ? "unknown" : (p.ok ? "ok" : "drift"))
                Text(p.error ?? p.detail ?? "").font(.system(size: 10)).foregroundColor(.secondary).padding(.leading, 14)
            }
            VStack(spacing: 2) { ForEach(sessions) { SessionRowView(s: $0) } }
        } else {
            noSnapshot
        }
    }

    var footer: some View {
        HStack {
            Text(store.fetchedAt.map { "Updated " + $0.formatted(date: .omitted, time: .standard) } ?? "Not updated").font(.system(size: 10)).foregroundColor(.secondary)
            Spacer()
            Text(store.refreshing ? "Refreshing" : "Refresh").font(.system(size: 11, weight: .medium)).foregroundColor(Theme.accentText)
                .contentShape(Rectangle()).onTapGesture { Task { await store.refresh() } }
            Text("Quit").font(.system(size: 11, weight: .medium)).foregroundColor(Theme.accentText).padding(.leading, 10)
                .contentShape(Rectangle()).onTapGesture { NSApplication.shared.terminate(nil) }
        }
    }
}

// One Mac's tab. This Mac reads live local numbers; the others read the route's 10-minute samples.
struct MacTab: View {
    let name: String
    @ObservedObject var store: Store
    @ObservedObject var local: Local
    var rules: [NameRule] { store.snapshot?.nameRules ?? [] }
    var isLocal: Bool { name == thisMachineName() }
    var machine: Machine? { store.snapshot?.machines.first { $0.name == name } }
    // The loaded local models list on one machine's tab: the section's own machine, else the config's, else this Mac.
    var showsModels: Bool {
        guard let m = store.snapshot?.models else { return false }
        return name == (m.machine ?? Config.shared.modelsMachine ?? thisMachineName())
    }

    func rowsFrom(_ p: [TopProc]?) -> [LocalProc] {
        (p ?? []).map { LocalProc(name: $0.name, cpu: $0.cpuPct, rssGB: $0.rssGB, procs: 1, raw: $0.raw ?? $0.name) }
    }

    var body: some View {
        HStack {
            Text(Fleet.label(name).uppercased()).font(.system(size: 13, weight: .bold))
            if isLocal { Text("this Mac").font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.accentText) }
            Spacer()
        }.padding(.top, 4)
        if isLocal { localBody } else { remoteBody }
    }

    @ViewBuilder var localBody: some View {
        HStack(alignment: .center, spacing: 14) {
            Ring(pct: local.cpu, level: levelForCPU(local.cpu), label: "CPU", value: pct0(local.cpu), size: 62)
            Spark(points: local.cpuHistory, ceiling: 100, empty: "sampling").frame(maxWidth: .infinity)
        }
        details(load: local.load, cores: ProcessInfo.processInfo.activeProcessorCount, uptime: local.uptimeS, ram: local.ram, swap: local.swapUsedGB, ssd: local.ssd, ssdFree: local.ssdFreeGB, net: true)
        thermalBlock
        if showsModels { ModelsBlock(m: store.snapshot?.models) }
        // The snapshot names node, bun and python by the tool they run (it reads command lines); the app reads only
        // process names. So this Mac's lists come from the route when it answered, else from the local ps.
        if let m = machine, !(m.top ?? []).isEmpty {
            procList("Top by RAM", rowsFrom(m.top), note: ageNote(m.asOf))
            procList("Top by CPU", rowsFrom(m.topCpu), note: ageNote(m.asOf))
        } else {
            let g = groupLocal(local.rawTop, rules)
            procList("Top by RAM", g.sorted { $0.rssGB > $1.rssGB }.prefix(5).map { $0 })
            procList("Top by CPU", g.sorted { $0.cpu > $1.cpu }.prefix(5).map { $0 })
        }
    }

    // Die temperature and fan: the live readings, then the last 24 h from telemetry.db (one row a minute).
    @ViewBuilder var thermalBlock: some View {
        if local.temp != nil || local.fanCount > 0 {
            if let t = local.temp { Row(level: levelForTemp(t), label: "CPU temperature", value: String(format: "%.0f °F", fahrenheit(t))) }
            Row(level: .unknown, label: "Fan", value: local.fanCount == 0 ? "no fan" : (fanIsOn(local.fanRPM) ? "\(fanLevel(local.fanRPM, min: local.fanMinRPM, max: local.fanMaxRPM).label)  \(Int(local.fanRPM ?? 0)) rpm" : "off"))
            SectionHeader(text: "Temperature, last 24 h", note: dayNote(local.day.compactMap { $0.tempC.map(fahrenheit) }, "°F"))
            Spark(points: local.day.compactMap { r in r.tempC.map { HistoryPoint(at: Date(timeIntervalSince1970: Double(r.ts)), pct: $0) } },
                  ceiling: 100, floor: 20, empty: "recording, one point a minute")
            if local.fanCount > 0 {
                SectionHeader(text: "Fan, last 24 h", note: dayNote(local.day.compactMap { $0.fanRPM }, " rpm"))
                Spark(points: local.day.compactMap { r in r.fanRPM.map { HistoryPoint(at: Date(timeIntervalSince1970: Double(r.ts)), pct: $0) } },
                      empty: "recording, one point a minute")
            }
        }
    }

    @ViewBuilder var remoteBody: some View {
        if let m = machine {
            if !m.reachable {
                Text("Unreachable. Last reading \(ageText(Date().timeIntervalSince(Date(timeIntervalSince1970: Double(m.asOf ?? 0) / 1000)))) ago.")
                    .font(.system(size: 12, weight: .semibold)).foregroundColor(color(.bad))
                if let e = m.error { Text(e).font(.system(size: 10)).foregroundColor(.secondary) }
            } else {
                HStack(alignment: .center, spacing: 14) {
                    Ring(pct: m.cpuPct, level: levelForCPU(m.cpuPct), label: "CPU", value: pct0(m.cpuPct), size: 62)
                    Spark(points: store.machineHist[name] ?? [], ceiling: 100, empty: "10-min samples; collecting").frame(maxWidth: .infinity)
                }
                details(load: m.load ?? [], cores: m.cores, uptime: m.uptimeS.map { Double($0) }, ram: m.usedPct, swap: m.swapGB,
                        ssd: m.diskUsedPct, ssdFree: m.diskFreeGB, net: false)
                if let t = m.tempC { Row(level: levelForTemp(t), label: "CPU temperature", value: String(format: "%.0f °F", fahrenheit(t))) }
                if showsModels { ModelsBlock(m: store.snapshot?.models) }
                procList("Top by RAM", rowsFrom(m.top))
                procList("Top by CPU", rowsFrom(m.topCpu))
            }
        } else {
            Text(store.lastError ?? "no reading yet").font(.system(size: 12)).foregroundColor(.secondary)
        }
    }

    @ViewBuilder func details(load: [Double], cores: Int?, uptime: Double?, ram: Double?, swap: Double?, ssd: Double?, ssdFree: Double?, net: Bool) -> some View {
        Row(level: load.count == 3 ? levelForLoad(load15: load[2], cores: cores) : .unknown, label: "Load average",
            value: load.count == 3 ? String(format: "%.2f  %.2f  %.2f", load[0], load[1], load[2]) + (cores.map { "  /  \($0) cores" } ?? "") : "--")
        Row(level: .unknown, label: "Uptime", value: uptime.map { uptimeText($0) } ?? "--")
        Row(level: levelForRAM(ram), label: "RAM used", value: pct0(ram))
        Row(level: levelForSwap(swap), label: "Swap", value: swap.map { String(format: "%.1f GB", $0) } ?? "--")
        Row(level: levelForSSD(ssd), label: "SSD used", value: pct0(ssd) + (ssdFree.map { String(format: "  (%.0f GB free)", $0) } ?? ""))
        if net { Row(level: .unknown, label: "Network", value: "up \(rateText(local.upKBs))  down \(rateText(local.downKBs))") }
    }

    @ViewBuilder func procList(_ title: String, _ rows: [LocalProc], note: String? = nil) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
            if let n = note { Text(n).font(.system(size: 9)).foregroundColor(.secondary.opacity(0.8)) }
        }.padding(.top, 5)
        if rows.isEmpty { Text("No process data yet.").font(.system(size: 11)).foregroundColor(.secondary) }
        ForEach(rows) { p in
            HStack {
                Text(p.name).font(.system(size: 12)).lineLimit(1).truncationMode(.tail).help(p.raw).layoutPriority(0)
                Spacer(minLength: 8)
                Text(String(format: "%.1f GB", p.rssGB)).font(.system(size: 12, weight: .bold)).monospacedDigit().frame(width: 62, alignment: .trailing).layoutPriority(1)
                Text(String(format: "%.0f%%", p.cpu)).font(.system(size: 11)).foregroundColor(.secondary).monospacedDigit().frame(width: 38, alignment: .trailing).layoutPriority(1)
            }
        }
    }
}

// "44-61 °C" over the day; nil with no samples.
func dayNote(_ v: [Double], _ unit: String) -> String? {
    guard let lo = v.min(), let hi = v.max() else { return nil }
    return String(format: "%.0f-%.0f", lo, hi) + unit
}

// A section older than 2 minutes says so in grey, so stale numbers never look live. nil when fresh or unknown.
func ageNote(_ ms: Int64?) -> String? {
    guard let ms = ms, ms > 0 else { return nil }
    let age = Date().timeIntervalSince(Date(timeIntervalSince1970: Double(ms) / 1000))
    return age > 120 ? "\(ageText(age)) ago" : nil
}

// "(9 open: mini 6, laptop 3)" - open sessions in total and per Mac.
func sessionCounts(_ ss: [Session]) -> String {
    var by: [String: Int] = [:]
    for s in ss { by[s.machine, default: 0] += 1 }
    let parts = by.keys.sorted().map { "\($0) \(by[$0]!)" }
    return "(\(ss.count) open" + (parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")) + ")"
}

extension PopoverView {
    // Keyboard: 1-5 pick a tab, R refreshes. (Esc closes: the popover is transient.) Hidden buttons carry the shortcuts.
    var keys: some View {
        ZStack {
            ForEach(Array(store.tabs.enumerated()), id: \.offset) { i, t in
                Button("") { store.tab = t.id }.keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: [])
            }
            Button("") { Task { await store.refresh() } }.keyboardShortcut("r", modifiers: [])
        }.opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
    }
}

func modelCount(_ n: Int) -> String { n == 1 ? "1 model" : "\(n) models" }
func minutesText(_ s: Int) -> String { s < 90 ? "\(max(s, 0)) s" : "\(s / 60) min" }

// LOCAL MODELS (one machine's tab): what the local model server holds in memory now. Orange past 60 GB together.
struct ModelsBlock: View {
    let m: ModelsSection?
    var body: some View {
        SectionHeader(text: "Local models", note: ageNote(m?.asOf))
        if let m = m {
            if let e = m.error {
                Text(e).font(.system(size: 11)).foregroundColor(.secondary)
            } else if m.items.isEmpty {
                Text("No models loaded").font(.system(size: 11)).foregroundColor(.secondary)
            } else {
                let total = m.totalGB ?? m.items.reduce(0) { $0 + $1.sizeGB }
                let lvl: Level = total > 60 ? .warn : .ok
                Row(level: lvl, label: "\(modelCount(m.items.count)), \(String(format: "%.0f", total)) GB" + (m.ramGB.map { String(format: " of %.0f GB", $0) } ?? ""), value: "")
                ForEach(m.items) { it in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(it.name).font(.system(size: 12)).lineLimit(1).truncationMode(.tail).help(it.name)
                            Spacer(minLength: 8)
                            Text(String(format: "%.1f GB", it.sizeGB)).font(.system(size: 12, weight: .bold)).monospacedDigit()
                        }
                        Text(detail(it)).font(.system(size: 10)).foregroundColor(.secondary)
                    }
                }
            }
        } else {
            Text("No model data yet.").font(.system(size: 11)).foregroundColor(.secondary)
        }
    }
    func detail(_ it: LocalModelItem) -> String {
        var p: [String] = []
        if let c = it.contextLength, c > 0 { p.append(c >= 1024 ? "\(c / 1024)k context" : "\(c) context") }
        if it.idleKnown ?? false, let i = it.idleS { p.append("idle \(minutesText(i))") }
        if let e = it.expiresInS { p.append("unloads in \(minutesText(e))") }
        return p.joined(separator: " · ")
    }
}

// Shown in °F; stored and compared in °C.
func fahrenheit(_ c: Double) -> Double { c * 9 / 5 + 32 }
