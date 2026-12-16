import Foundation
import SwiftUI
import AppKit

struct HistoryPoint { var at: Date; var pct: Double }

// Polls the endpoint every 30 s and keeps the last good snapshot. A failed poll never clears it:
// the popover shows the old numbers greyed out with their age.
@MainActor
final class Store: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var fetchedAt: Date?
    @Published var lastError: String?
    @Published var history: [HistoryPoint] = []
    @Published var refreshing = false
    @Published var popoverHeight: CGFloat = 0
    @Published var tab: String = UserDefaults.standard.string(forKey: "tab") ?? "overview" {
        didSet { UserDefaults.standard.set(tab, forKey: "tab") }
    }
    // The route samples each Mac every 10 minutes; these are the readings, one point per new sample.
    @Published var machineHist: [String: [HistoryPoint]] = [:]
    var shot = false

    // Tabs: overview, one per machine, sessions (only when the snapshot has a sessions section). Config.tabs picks and orders.
    var tabs: [(id: String, label: String)] {
        var all: [(id: String, label: String)] = [("overview", "Overview")]
        all += Fleet.machines.map { ($0.id, Fleet.label($0.id)) }
        if snapshot?.sessions != nil { all.append(("sessions", "Sessions")) }
        guard let want = Config.shared.tabs else { return all }
        return want.compactMap { w in all.first { $0.id == w } }
    }

    // CC_HOST and the `host` defaults key override the config's source.
    var source: String {
        Config.shared.resolvedSource(defaultsHost: UserDefaults.standard.string(forKey: "host"))
    }
    private var timer: Timer?

    func start() {
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: Config.shared.refresh, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    var stale: Bool {
        guard let t = fetchedAt else { return true }
        return lastError != nil || Date().timeIntervalSince(t) > 90
    }

    func refresh() async {
        refreshing = true
        defer { refreshing = false }
        guard let url = URL(string: source) else { lastError = "bad source \(source)"; return }
        do {
            let data: Data
            if url.isFileURL {
                data = try Data(contentsOf: url)
            } else {
                var req = URLRequest(url: url)
                req.timeoutInterval = 10
                let (d, resp) = try await URLSession.shared.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    lastError = "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0) from \(url.host ?? source)"
                    return
                }
                data = d
            }
            let s = try JSONDecoder().decode(Snapshot.self, from: data)
            snapshot = s
            Fleet.snapshotNames = s.machines.map { $0.name }
            for m in s.machines where m.reachable {
                guard let c = m.cpuPct, let a = m.asOf else { continue }
                let t = Date(timeIntervalSince1970: Double(a) / 1000)
                var h = machineHist[m.name] ?? []
                if h.last?.at != t { h.append(HistoryPoint(at: t, pct: c)); machineHist[m.name] = Array(h.suffix(24)) }
            }
            fetchedAt = Date()
            lastError = nil
            if let p = s.claude.weekly?.pct {
                history.append(HistoryPoint(at: Date(), pct: p))
                let cutoff = Date().addingTimeInterval(-2 * 3600)
                history.removeAll { $0.at < cutoff }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // Worst Mac by free memory; nil when no Mac reported a number.
    var worstMem: Machine? {
        snapshot?.machines.filter { $0.reachable && $0.usedPct != nil }.max { $0.usedPct! < $1.usedPct! }
    }
    var anyUnreachable: Bool { snapshot?.machines.contains { !$0.reachable } ?? false }
    var lowestDisk: Double? { snapshot?.machines.compactMap { $0.diskFreeGB }.min() }
}
