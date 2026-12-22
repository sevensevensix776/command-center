import Foundation

// The snapshot JSON the app reads (contract: docs/SNAPSHOT.md). Every section is optional and can carry its own
// error; a section that is absent is hidden, never an error. Times are unix milliseconds.
struct Window: Codable { var pct: Double; var resetsAt: Int64? }
struct CodexUsage: Codable { var fiveHour: Window?; var weekly: Window?; var asOf: Int64? }
// Codex refuses runs: which limit, since when, and when it should work again (exact, or the latest it can be).
struct CodexBlocked: Codable {
    var reason: String; var since: Int64; var clearsBy: Int64; var exact: Bool?
    var weekly: Window?; var asOf: Int64?
}
struct ClaudeSection: Codable {
    var fiveHour: Window?; var weekly: Window?; var codex: CodexUsage?
    var asOf: Int64?; var error: String?; var codexError: String?; var codexBlocked: CodexBlocked?
    var history: [HistPoint]?; var historyError: String?
    var isEmpty: Bool { fiveHour == nil && weekly == nil }
}
struct HistPoint: Codable { var t: Int64; var pct: Double }
struct TopProc: Codable, Identifiable {
    var name: String; var rssGB: Double; var cpuPct: Double; var raw: String?
    var id: String { name }
}
struct Machine: Codable, Identifiable {
    var name: String
    var memFreePct: Double?; var swapGB: Double?; var diskFreeGB: Double?; var cpuPct: Double?
    var memUsedPct: Double?; var diskUsedPct: Double?; var uptimeS: Int64?
    var load: [Double]?; var cores: Int?; var topCpu: [TopProc]?
    var tempC: Double?
    var top: [TopProc]?; var asOf: Int64?; var reachable: Bool; var error: String?
    var id: String { name }
}

// One open coding session. The terminal key is configurable (Config.terminalKey, default "terminal").
struct Session: Decodable, Identifiable {
    var name: String; var machine: String; var alive: Bool; var idleMin: Int
    var terminal: String; var cwd: String; var pin: Bool; var status: String?
    var id: String { name + "|" + terminal }

    struct Key: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue s: String) { self.stringValue = s }
        init?(intValue: Int) { nil }
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        name = try c.decode(String.self, forKey: Key("name"))
        machine = try c.decodeIfPresent(String.self, forKey: Key("machine")) ?? ""
        alive = try c.decodeIfPresent(Bool.self, forKey: Key("alive")) ?? true
        idleMin = try c.decodeIfPresent(Int.self, forKey: Key("idleMin")) ?? 0
        terminal = try c.decodeIfPresent(String.self, forKey: Key(Config.shared.terminalKey ?? "terminal")) ?? ""
        cwd = try c.decodeIfPresent(String.self, forKey: Key("cwd")) ?? ""
        pin = try c.decodeIfPresent(Bool.self, forKey: Key("pin")) ?? false
        status = try c.decodeIfPresent(String.self, forKey: Key("status"))
    }
}
struct NameRule: Codable { var match: String; var name: String }
struct AgentLimitHit: Codable { var at: Int64; var tokens5h: Int64; var tokens7d: Int64 }
struct AgentQuota: Codable { var group: String; var window: String; var remainingPct: Double; var resetsAt: Int64 }
// An optional extra coding agent: prompts today, last active, and quota windows. Its snapshot key is Config.agentKey.
struct AgentUsage: Codable {
    var promptsToday: Int?; var lastActiveMs: Int64?; var rateLimited: Bool?; var asOf: Int64?; var error: String?
    var quota: [AgentQuota]?; var quotaError: String?
    var tokens5h: Int64?; var tokens7d: Int64?; var turns5h: Int64?; var turns7d: Int64?; var ledgerAsOf: Int64?; var lastLimitHit: AgentLimitHit?
}
struct DeployItem: Codable, Identifiable {
    var service: String; var sha: String; var startedMs: Int64; var endedMs: Int64?; var state: String
    var id: String { service + sha + String(startedMs) }
}
struct DeploysSection: Codable { var items: [DeployItem]; var asOf: Int64?; var error: String? }
struct LocalModelItem: Codable, Identifiable {
    var name: String; var sizeGB: Double; var contextLength: Int?; var expiresInS: Int?; var idleS: Int?; var idleKnown: Bool?
    var id: String { name }
}
struct ModelsSection: Codable {
    var items: [LocalModelItem]; var totalGB: Double?; var ramGB: Double?; var asOf: Int64?; var error: String?
    var machine: String?   // which machine holds them; else Config.modelsMachine, else this Mac
}
struct Parity: Codable { var ok: Bool; var detail: String?; var error: String? }

struct Snapshot: Decodable {
    var asOf: Int64?
    var claude: ClaudeSection
    var machines: [Machine]; var machinesError: String?
    var sessions: [Session]?; var sessionsError: String?
    var parity: Parity?
    var agent: AgentUsage?
    var nameRules: [NameRule]?
    var deploys: DeploysSection?
    var models: ModelsSection?

    private struct Key: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue s: String) { self.stringValue = s }
        init?(intValue: Int) { nil }
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        asOf = try c.decodeIfPresent(Int64.self, forKey: Key("asOf"))
        claude = try c.decodeIfPresent(ClaudeSection.self, forKey: Key("claude")) ?? ClaudeSection()
        machines = try c.decodeIfPresent([Machine].self, forKey: Key("machines")) ?? []
        machinesError = try c.decodeIfPresent(String.self, forKey: Key("machinesError"))
        sessions = try c.decodeIfPresent([Session].self, forKey: Key("sessions"))
        sessionsError = try c.decodeIfPresent(String.self, forKey: Key("sessionsError"))
        parity = try c.decodeIfPresent(Parity.self, forKey: Key("parity"))
        agent = try c.decodeIfPresent(AgentUsage.self, forKey: Key(Config.shared.agentKey ?? "agent"))
        nameRules = try c.decodeIfPresent([NameRule].self, forKey: Key("nameRules"))
        deploys = try c.decodeIfPresent(DeploysSection.self, forKey: Key("deploys"))
        models = try c.decodeIfPresent(ModelsSection.self, forKey: Key("models"))
    }
}


enum Level { case ok, warn, bad, unknown }

func worse(_ a: Level, _ b: Level) -> Level {
    func rank(_ l: Level) -> Int { switch l { case .bad: return 3; case .warn: return 2; case .unknown: return 1; case .ok: return 0 } }
    return rank(a) >= rank(b) ? a : b
}

extension Machine {
    // RAM % used, from the snapshot's used figure when it sends one, else 100 - free.
    var usedPct: Double? { memUsedPct ?? memFreePct.map { 100 - $0 } }
}
