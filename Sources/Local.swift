import Foundation
import Darwin
import SwiftUI

struct LocalProc: Identifiable {
    var name: String; var cpu: Double; var rssGB: Double; var procs: Int = 1; var raw: String = ""
    var id: String { name }
}

// This Mac's live numbers, sampled in the app every 2 s with no network round trip: CPU from host_processor_info
// tick deltas, RAM from vm_statistics64, SSD from the / volume, network from getifaddrs byte deltas.
@MainActor
final class Local: ObservableObject {
    @Published var cpu: Double?          // smoothed (~20 s average, 2-point step) — what every label shows
    @Published var cpuNow: Double?       // the raw 2 s reading, for the spark line
    @Published var ram: Double?          // % used, Stats' formula
    @Published var ramAlt: Double?       // active+wired+compressed over total, for comparison
    @Published var ssd: Double?          // % used
    @Published var ssdFreeGB: Double?
    @Published var upKBs: Double = 0
    @Published var downKBs: Double = 0
    @Published var load: [Double] = [0, 0, 0]
    @Published var uptimeS: Double = 0
    @Published var swapUsedGB: Double?
    @Published var swapTotalGB: Double?
    @Published var cpuHistory: [HistoryPoint] = []
    @Published var rawTop: [LocalProc] = []
    @Published var temp: Double?         // CPU-die mean, ~20 s average, 1-degree step
    @Published var fanRPM: Double?       // fastest fan right now; nil = no fan
    @Published var fanCount = 0
    @Published var fanMinRPM: Double?
    @Published var fanMaxRPM: Double?
    @Published var tempHistory: [HistoryPoint] = []   // last 2 min at 2 s, for the live spark
    @Published var fanHistory: [HistoryPoint] = []
    @Published var day: [TelemetryRow] = []            // last 24 h from telemetry.db, one row a minute

    private var prevTicks: (busy: UInt64, total: UInt64)?
    private var prevNet: (rx: UInt64, tx: UInt64, at: Date)?
    private var timer: Timer?
    private var psTick = 0
    private var cpuAvg: Double?
    private var tempAvg: Double?
    private let sensors = Sensors()
    private let telemetry: TelemetryDB?
    private var lastMinute: Int64 = 0
    private var writes = 0

    // record: false for --shot, which must not write rows.
    init(record: Bool = true) { telemetry = record ? TelemetryDB() : nil }

    func start() {
        telemetry?.prune()
        reloadDay()
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func sample() {
        if let c = Local.cpuTicks() {
            if let p = prevTicks, c.total > p.total {
                let raw = Double(c.busy - p.busy) / Double(c.total - p.total) * 100
                cpuNow = raw
                // A 2 s delta swings 15-40 points as jobs start and stop. Show a ~20 s moving average
                // (time constant 20 s at a 2 s tick) and move the label only when it shifts 2+ points.
                let avg = Local.smooth(prev: cpuAvg, raw: raw)
                cpuAvg = avg
                if cpu == nil || abs(avg - (cpu ?? 0)) >= 2 { cpu = avg }
                cpuHistory.append(HistoryPoint(at: Date(), pct: avg))
                if cpuHistory.count > 60 { cpuHistory.removeFirst(cpuHistory.count - 60) }
            }
            prevTicks = c
        }
        if let m = Local.memory() { ram = m.stats; ramAlt = m.alt }
        if let d = Local.disk() { ssd = d.usedPct; ssdFreeGB = d.freeGB }
        if let n = Local.netBytes() {
            let now = Date()
            if let p = prevNet {
                let dt = max(now.timeIntervalSince(p.at), 0.1)
                downKBs = Double(Local.delta(n.rx, p.rx)) / 1024 / dt
                upKBs = Double(Local.delta(n.tx, p.tx)) / 1024 / dt
            }
            prevNet = (n.rx, n.tx, now)
        }
        var l = [Double](repeating: 0, count: 3)
        if getloadavg(&l, 3) == 3 { load = l }
        uptimeS = Local.uptime()
        if let s = Local.swap() { swapUsedGB = s.used; swapTotalGB = s.total }
        sampleThermal()
        recordMinute()
        psTick += 1
        if psTick % 3 == 1 { Task { let t = await Local.topProcs(); self.rawTop = t } }
    }

    func sampleThermal() {
        if let t = sensors.dieTemp() {
            let avg = Local.smooth(prev: tempAvg, raw: t)
            tempAvg = avg
            if temp == nil || abs(avg - (temp ?? 0)) >= 1 { temp = avg }
            tempHistory.append(HistoryPoint(at: Date(), pct: avg))
            if tempHistory.count > 60 { tempHistory.removeFirst(tempHistory.count - 60) }
        }
        let f = sensors.fan()
        fanCount = f.count
        fanMinRPM = f.minRPM
        fanMaxRPM = f.maxRPM
        fanRPM = f.rpm
        fanHistory.append(HistoryPoint(at: Date(), pct: f.rpm ?? 0))
        if fanHistory.count > 60 { fanHistory.removeFirst(fanHistory.count - 60) }
    }

    // One row a minute: the 20 s CPU average, RAM, die temperature (average), fan, 1-minute load.
    func recordMinute() {
        guard let db = telemetry, cpuAvg != nil else { return }
        let key = minuteKey(Date())
        guard key != lastMinute else { return }
        lastMinute = key
        db.insert(TelemetryRow(ts: key, cpu: cpuAvg, ram: ram, tempC: tempAvg, fanRPM: fanCount > 0 ? fanRPM : nil,
                               load1: load[0], fanOn: fanCount > 0 ? fanIsOn(fanRPM) : nil))
        writes += 1
        if writes % 60 == 0 { db.prune() }
        reloadDay()
    }

    func reloadDay() {
        day = telemetry?.rows(since: Int64(Date().timeIntervalSince1970) - 86_400) ?? []
    }

    // MARK: readers

    // Exponential moving average: alpha = 1 - e^(-tick/tau), tick 2 s, tau 20 s (about 0.095).
    nonisolated static func smooth(prev: Double?, raw: Double, tick: Double = 2, tau: Double = 20) -> Double {
        guard let prev else { return raw }
        let a = 1 - exp(-tick / tau)
        return prev + a * (raw - prev)
    }

    // The sum over cores of busy and total ticks; the percentage is the delta between two reads.
    static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        var n: natural_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &n, &info, &count) == KERN_SUCCESS, let info = info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        var busy: UInt64 = 0, total: UInt64 = 0
        let max = Int(CPU_STATE_MAX)
        for i in 0..<Int(n) {
            let u = UInt64(info[i * max + Int(CPU_STATE_USER)]), s = UInt64(info[i * max + Int(CPU_STATE_SYSTEM)])
            let ni = UInt64(info[i * max + Int(CPU_STATE_NICE)]), id = UInt64(info[i * max + Int(CPU_STATE_IDLE)])
            busy += u + s + ni
            total += u + s + ni + id
        }
        return (busy, total)
    }

    // stats: Stats' own formula (active + inactive + speculative + wired + compressed - purgeable - external).
    // alt: active + wired + compressed.
    static func memory() -> (stats: Double, alt: Double)? {
        var st = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &st) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return nil }
        let page = Double(getpagesize())
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let active = Double(st.active_count) * page, inactive = Double(st.inactive_count) * page
        let spec = Double(st.speculative_count) * page, wired = Double(st.wire_count) * page
        let comp = Double(st.compressor_page_count) * page
        let purg = Double(st.purgeable_count) * page, ext = Double(st.external_page_count) * page
        let used = active + inactive + spec + wired + comp - purg - ext
        return (min(max(used / total * 100, 0), 100), (active + wired + comp) / total * 100)
    }

    static func disk() -> (usedPct: Double, freeGB: Double)? {
        let u = URL(fileURLWithPath: "/")
        guard let v = try? u.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let t = v.volumeTotalCapacity, let f = v.volumeAvailableCapacityForImportantUsage, t > 0 else { return nil }
        let free = Double(f)
        return ((Double(t) - free) / Double(t) * 100, free / 1_000_000_000)
    }

    static func netBytes() -> (rx: UInt64, tx: UInt64)? {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return nil }
        defer { freeifaddrs(ifap) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let a = p {
            let name = String(cString: a.pointee.ifa_name)
            let flags = Int32(a.pointee.ifa_flags)
            if name.hasPrefix("en"), flags & IFF_UP != 0, flags & IFF_RUNNING != 0,
               let addr = a.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK), let data = a.pointee.ifa_data {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                rx += UInt64(d.ifi_ibytes); tx += UInt64(d.ifi_obytes)
            }
            p = a.pointee.ifa_next
        }
        return (rx, tx)
    }
    // Interface counters are 32-bit and wrap.
    static func delta(_ now: UInt64, _ prev: UInt64) -> UInt64 {
        now >= prev ? now - prev : now + (1 << 32) - prev
    }

    static func uptime() -> Double {
        var tv = timeval(); var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return 0 }
        return Date().timeIntervalSince1970 - Double(tv.tv_sec)
    }

    static func swap() -> (used: Double, total: Double)? {
        var s = xsw_usage(); var size = MemoryLayout<xsw_usage>.stride
        guard sysctlbyname("vm.swapusage", &s, &size, nil, 0) == 0 else { return nil }
        return (Double(s.xsu_used) / 1_073_741_824, Double(s.xsu_total) / 1_073_741_824)
    }

    nonisolated static func topProcs() async -> [LocalProc] {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/ps")
                p.arguments = ["-Aceo", "pcpu=,rss=,comm=", "-r"]
                let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { cont.resume(returning: []); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                var out: [LocalProc] = []
                for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                    let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                    guard f.count == 3, let c = Double(f[0]), let r = Double(f[1]) else { continue }
                    let name = String(f[2])
                    if ["ps", "top"].contains(name) { continue }
                    if let i = out.firstIndex(where: { $0.name == name }) { out[i].cpu += c; out[i].rssGB += r / 1_048_576; out[i].procs += 1 }
                    else { out.append(LocalProc(name: name, cpu: c, rssGB: r / 1_048_576, procs: 1, raw: name)) }
                }
                out.sort { $0.cpu > $1.cpu }
                cont.resume(returning: out)
            }
        }
    }
}

func rateText(_ kb: Double) -> String {
    if kb >= 1024 { return String(format: "%.1f MB/s", kb / 1024) }
    return String(format: "%.0f KB/s", kb)
}
func uptimeText(_ s: Double) -> String {
    let d = Int(s) / 86400, h = Int(s) % 86400 / 3600, m = Int(s) % 3600 / 60
    return d > 0 ? "\(d)d \(h)h" : "\(h)h \(m)m"
}
