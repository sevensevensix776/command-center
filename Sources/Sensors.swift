import Foundation
import IOKit

// Temperature and fan without sudo, the way Stats and macmon read them.
//  - Temperature: the private IOHIDEventSystemClient. Services matching PrimaryUsagePage 0xff00 / PrimaryUsage 5
//    are the thermal sensors; the Apple Silicon CPU die ones are named "PMU tdie*" (M1: "* MTR Temp Sensor").
//    Event type 15 is kIOHIDEventTypeTemperature; its field is 15 << 16.
//  - Fan: AppleSMC through IOConnectCallStructMethod (selector 2): FNum (count), F<n>Ac (actual RPM), F<n>Mn (min).
//    Both work as a normal user. Neither needs a helper daemon.
@_silgen_name("IOHIDEventSystemClientCreate") private func hidClientCreate(_ a: CFAllocator?) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventSystemClientSetMatching") private func hidSetMatching(_ c: AnyObject, _ m: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices") private func hidCopyServices(_ c: AnyObject) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyEvent") private func hidCopyEvent(_ s: AnyObject, _ t: Int64, _ o: Int32, _ x: Int64) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDServiceClientCopyProperty") private func hidCopyProperty(_ s: AnyObject, _ k: CFString) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventGetFloatValue") private func hidFloat(_ e: AnyObject, _ f: Int32) -> Double

private struct SMCVers { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
private struct SMCPLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
// Explicit pad bytes: C pads this struct to 12 bytes, Swift would pack the next field at 9.
private struct SMCKeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0, p1: UInt8 = 0, p2: UInt8 = 0, p3: UInt8 = 0 }
private typealias Bytes32 = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                             UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)
private struct SMCKeyData {
    var key: UInt32 = 0
    var vers = SMCVers()
    var pLimit = SMCPLimit()
    var keyInfo = SMCKeyInfo()
    var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: Bytes32 = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

final class Sensors {
    struct Fan { var count: Int; var rpm: Double?; var minRPM: Double?; var maxRPM: Double? }   // rpm = fastest fan; nil when no fan

    private var hidServices: [AnyObject] = []
    private var smc: io_connect_t = 0

    init() {
        if let c = hidClientCreate(kCFAllocatorDefault)?.takeRetainedValue() {
            _ = hidSetMatching(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
            let all = (hidCopyServices(c)?.takeRetainedValue() as [AnyObject]?) ?? []
            func name(_ s: AnyObject) -> String { (hidCopyProperty(s, "Product" as CFString)?.takeRetainedValue() as? String) ?? "" }
            let die = all.filter { name($0).contains("tdie") }
            hidServices = die.isEmpty ? all.filter { name($0).contains("MTR Temp Sensor") } : die
            hidClient = c   // the services die with the client
        }
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        if svc != 0 { _ = IOServiceOpen(svc, mach_task_self_, 0, &smc); IOObjectRelease(svc) }
    }
    private var hidClient: AnyObject?

    // Mean of the CPU-die sensors right now, in degrees C; nil when the Mac exposes none.
    func dieTemp() -> Double? {
        let vals: [Double] = hidServices.compactMap { s in
            guard let e = hidCopyEvent(s, 15, 0, 0)?.takeRetainedValue() else { return nil }
            return hidFloat(e, 15 << 16)
        }
        return meanDieTemp(vals)
    }

    func fan() -> Fan {
        guard smc != 0, let n = readNumber("FNum"), n >= 1 else { return Fan(count: 0, rpm: nil, minRPM: nil, maxRPM: nil) }
        let count = Int(n)
        let rpms = (0..<count).compactMap { readNumber("F\($0)Ac") }
        return Fan(count: count, rpm: rpms.max(), minRPM: readNumber("F0Mn"), maxRPM: readNumber("F0Mx"))
    }

    // Decodes the types fans use: flt (little-endian Float32), ui8, ui16/ui32 (big-endian), fpe2.
    private func readNumber(_ key: String) -> Double? {
        guard let (type, b) = readKey(key), !b.isEmpty else { return nil }
        switch type {
        case "flt " where b.count >= 4: return Double(Float(bitPattern: UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24))
        case "ui8 ": return Double(b[0])
        case "ui16" where b.count >= 2: return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        case "ui32" where b.count >= 4: return Double(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        case "fpe2" where b.count >= 2: return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
        default: return nil
        }
    }

    private func call(_ i: SMCKeyData) -> SMCKeyData? {
        var inp = i, out = SMCKeyData(); var sz = MemoryLayout<SMCKeyData>.size
        let r = IOConnectCallStructMethod(smc, 2, &inp, MemoryLayout<SMCKeyData>.size, &out, &sz)
        return r == 0 && out.result == 0 ? out : nil
    }

    private func readKey(_ k: String) -> (String, [UInt8])? {
        func fcc(_ s: String) -> UInt32 { s.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
        var i = SMCKeyData(); i.key = fcc(k); i.data8 = 9          // read key info
        guard let info = call(i) else { return nil }
        var j = SMCKeyData(); j.key = fcc(k); j.keyInfo.dataSize = info.keyInfo.dataSize; j.data8 = 5   // read bytes
        guard let o = call(j) else { return nil }
        let t = info.keyInfo.dataType
        let ts = String(bytes: [UInt8(t >> 24), UInt8((t >> 16) & 255), UInt8((t >> 8) & 255), UInt8(t & 255)], encoding: .ascii) ?? ""
        let b = withUnsafeBytes(of: o.bytes) { Array($0.prefix(Int(info.keyInfo.dataSize))) }
        return (ts, b)
    }
}
