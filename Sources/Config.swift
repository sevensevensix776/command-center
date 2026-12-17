import Foundation

// User configuration: ~/.config/command-center/config.json (override the path with CC_CONFIG).
// Every field is optional. A missing, empty or unreadable file gives the defaults, so a stranger needs no setup.
// Foundation only, so the unit tests can compile it without the UI.

struct MachineSpec: Codable, Equatable {
    var id: String           // matches the `name` of a machine in the snapshot
    var label: String? = nil // shown in tabs and the table; default is the id, capitalised
}

struct Threshold: Equatable { var warn: Double; var bad: Double }

struct Config: Codable {
    var source: String? = nil              // snapshot URL (http, https or file)
    var refreshSeconds: Double? = nil
    var machines: [MachineSpec]? = nil
    var thisMachine: String? = nil
    // key -> {"warn": n, "bad": n}; keys: ram, cpu, ssd, swap, temp, usage. A missing key or bound keeps its default.
    var thresholds: [String: [String: Double]]? = nil
    var sessionOpenCommand: [String]? = nil // argv template; {name} {pin} {cwd} {terminal} {machine}
    var pinOpenCommand: [String]? = nil     // used instead for a pinned session
    var tabs: [String]? = nil               // "overview", "sessions", machine ids; order kept
    var modelsMachine: String? = nil        // machine tab that lists the loaded local models
    var agentKey: String? = nil             // snapshot key of the optional extra-agent usage section
    var terminalKey: String? = nil          // session key naming its terminal tab
    var labels: [String: String]? = nil     // agent, parity, noTerminal: display texts

    static let defaultSource = "http://127.0.0.1:8770/command-center"
    static let defaults: [String: Threshold] = [
        "ram": Threshold(warn: 70, bad: 90), "cpu": Threshold(warn: 70, bad: 90), "usage": Threshold(warn: 70, bad: 90),
        "ssd": Threshold(warn: 85, bad: 95), "swap": Threshold(warn: 4, bad: 8), "temp": Threshold(warn: 80, bad: 90),
    ]

    static var path: String {
        if let e = ProcessInfo.processInfo.environment["CC_CONFIG"], !e.isEmpty { return NSString(string: e).expandingTildeInPath }
        return NSString(string: "~/.config/command-center/config.json").expandingTildeInPath
    }

    static func load(path: String = Config.path) -> Config {
        guard let d = FileManager.default.contents(atPath: path), !d.isEmpty else { return Config() }
        do { return try JSONDecoder().decode(Config.self, from: d) } catch {
            FileHandle.standardError.write(Data("command-center: ignoring unreadable config \(path): \(error)\n".utf8))
            return Config()
        }
    }

    // Loaded once at launch; edit the file and relaunch.
    static let shared = Config.load()

    func threshold(_ key: String) -> Threshold {
        let base = Config.defaults[key] ?? Threshold(warn: 70, bad: 90)
        let o = thresholds?[key]
        return Threshold(warn: o?["warn"] ?? base.warn, bad: o?["bad"] ?? base.bad)
    }
    var refresh: Double { max(5, refreshSeconds ?? 30) }
    func label(_ key: String, _ fallback: String) -> String { labels?[key] ?? fallback }

    // Where to read the snapshot. CC_HOST (host:port) and the `host` defaults key keep working as overrides.
    func resolvedSource(env: [String: String] = ProcessInfo.processInfo.environment, defaultsHost: String? = nil) -> String {
        if let h = env["CC_HOST"], !h.isEmpty { return "http://\(h)/command-center" }
        if let h = defaultsHost, !h.isEmpty { return "http://\(h)/command-center" }
        return source ?? Config.defaultSource
    }
}

// Higher is worse (percent used, GB of swap, degrees C).
func levelHigh(_ key: String, _ v: Double?, _ c: Config = Config.shared) -> Level {
    guard let v = v else { return .unknown }
    let t = c.threshold(key)
    return v >= t.bad ? .bad : v >= t.warn ? .warn : .ok
}
func levelForRAM(_ v: Double?) -> Level { levelHigh("ram", v) }
func levelForCPU(_ v: Double?) -> Level { levelHigh("cpu", v) }
func levelForSSD(_ v: Double?) -> Level { levelHigh("ssd", v) }
func levelForSwap(_ v: Double?) -> Level { levelHigh("swap", v) }
func levelForTemp(_ v: Double?) -> Level { levelHigh("temp", v) }
func levelForUsage(_ v: Double?) -> Level { levelHigh("usage", v) }
// Load is judged per core, on the 15-minute average: under 0.7 is healthy, up to 1.0 is busy, over 1.0 is queueing.
func levelForLoad(load15: Double?, cores: Int?) -> Level {
    guard let l = load15, let c = cores, c > 0 else { return .unknown }
    let per = l / Double(c)
    return per > 1.0 ? .bad : per >= 0.7 ? .warn : .ok
}

// The machines the UI knows: the config's ordered list, else whatever the snapshot holds, in its order.
enum Fleet {
    nonisolated(unsafe) static var snapshotNames: [String] = []   // set by the Store after each poll

    static var machines: [MachineSpec] { Config.shared.machines ?? snapshotNames.map { MachineSpec(id: $0) } }
    static var ids: [String] { machines.map { $0.id } }
    static func label(_ id: String) -> String {
        machines.first { $0.id == id }?.label ?? id.prefix(1).uppercased() + id.dropFirst()
    }

    // Which machine is "this Mac": CC_ME, then the config, then the machine whose id is in the hostname, else the first.
    static func me(env: [String: String] = ProcessInfo.processInfo.environment, host: String = ProcessInfo.processInfo.hostName,
                   config: Config = Config.shared, ids: [String]? = nil) -> String {
        resolveMe(env: env, host: host, config: config, ids: ids).name
    }

    // guessed: nothing named this Mac (no CC_ME, no thisMachine, no id in the hostname), so the first machine in
    // the list was picked. With no config that is the first machine of the example snapshot, so the UI says so.
    static func resolveMe(env: [String: String] = ProcessInfo.processInfo.environment, host: String = ProcessInfo.processInfo.hostName,
                          config: Config = Config.shared, ids: [String]? = nil) -> (name: String, guessed: Bool) {
        if let e = env["CC_ME"], !e.isEmpty { return (e, false) }
        if let t = config.thisMachine, !t.isEmpty { return (t, false) }
        let all = ids ?? Fleet.ids
        let h = host.lowercased()
        if let m = all.first(where: { h.contains($0.lowercased()) }) { return (m, false) }
        return (all.first ?? "", !all.isEmpty)
    }

    nonisolated(unsafe) private static var warned = false
    // True when "this Mac" is a guess. Logs it once to stderr (the LaunchAgent log).
    static func meIsGuess() -> Bool {
        let r = resolveMe()
        if r.guessed && !warned {
            warned = true
            FileHandle.standardError.write(Data("command-center: no machine named this Mac (no thisMachine in \(Config.path), no machine id in the hostname); using '\(r.name)'. Set thisMachine or CC_ME.\n".utf8))
        }
        return r.guessed
    }
}
func thisMachineName() -> String { Fleet.me() }
