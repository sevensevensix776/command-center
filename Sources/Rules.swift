import Foundation

// Pure rules for temperature and fan readings. No UI types, so Tests/run.sh compiles this file alone.

// "On" means the SMC reports a positive actual speed. A Mac with no fan (FNum 0 or no key) never reports one.
func fanIsOn(_ rpm: Double?) -> Bool { (rpm ?? 0) > 0 }

// Fan speed as a step, so the menu bar can show "how hard" at a glance (a request: "can the fan be on with
// different speeds?"). Placed between the fan's own min and max RPM (SMC F0Mn/F0Mx); without them, 1200/4500 rpm.
enum FanLevel: Int { case off = 0, low, medium, high
    var label: String { ["off", "low", "medium", "high"][rawValue] }
}
func fanLevel(_ rpm: Double?, min lo: Double?, max hi: Double?) -> FanLevel {
    guard let r = rpm, r > 0 else { return .off }
    let a = lo ?? 1200, b = max(hi ?? 4500, a + 1)
    let f = (r - a) / (b - a)
    return f < 0.25 ? .low : (f < 0.6 ? .medium : .high)
}

// The die temperature is the mean of the CPU-die sensors. A sensor that reads a sentinel (-9201 seen on a PMU
// channel, 0 on a sleeping one) or a value no chip can hold is dropped, so one bad channel cannot move the mean.
func meanDieTemp(_ readings: [Double]) -> Double? {
    let ok = readings.filter { $0 > 0 && $0 < 130 }
    return ok.isEmpty ? nil : ok.reduce(0, +) / Double(ok.count)
}

// Rows older than this (unix seconds) are pruned.
func retentionCutoff(now: Date, days: Int = 90) -> Int64 {
    Int64(now.timeIntervalSince1970) - Int64(days) * 86_400
}

// One telemetry row per minute: the timestamp rounded down to the minute.
func minuteKey(_ d: Date) -> Int64 { Int64(d.timeIntervalSince1970) / 60 * 60 }
