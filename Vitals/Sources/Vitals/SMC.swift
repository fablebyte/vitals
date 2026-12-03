import Foundation
import IOKit

/// Bare-metal SMC access. Values are read through AppleSMC's user client;
/// no root and no helper daemon are required on Apple silicon.
final class SMC {
    private var conn: io_connect_t = 0
    private var isOpen = false

    private struct Discovery {
        var pKeys: [String]
        var eKeys: [String]
        var gpuKeys: [String]
        var ssdKeys: [String]
        var powerKey: String?
        var fanCount: Int
    }
    private var discovered: Discovery?

    // AppleSMC ABI: the input struct is exactly 80 bytes.
    private typealias Bytes32 = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                                 UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                                 UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                                 UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)
    private struct Vers { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
    private struct PLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    private struct KeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0 }
    private struct KeyData {
        var key: UInt32 = 0
        var vers = Vers()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: Bytes32 = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                              0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private static let cmdReadBytes: UInt8 = 5
    private static let cmdReadIndex: UInt8 = 8
    private static let cmdReadKeyInfo: UInt8 = 9

    init() {
        open()
    }

    private func open() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        isOpen = IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS
    }

    deinit {
        if isOpen { IOServiceClose(conn) }
    }

    private static func fourCC(_ s: String) -> UInt32 {
        var r: UInt32 = 0
        for c in s.utf8 { r = (r << 8) | UInt32(c) }
        return r
    }

    private static func fourCCString(_ v: UInt32) -> String {
        let bytes = [UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private func call(_ input: inout KeyData) -> KeyData? {
        guard isOpen else { return nil }
        var output = KeyData()
        var size = MemoryLayout<KeyData>.size
        let kr = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<KeyData>.size, &output, &size)
        guard kr == KERN_SUCCESS else { return nil }
        return output
    }

    private func keyInfo(_ key: UInt32) -> KeyData? {
        var input = KeyData()
        input.key = key
        input.data8 = Self.cmdReadKeyInfo
        guard let out = call(&input), out.result == 0 else { return nil }
        return out
    }

    private func rawValue(_ key: UInt32, size: UInt32) -> [UInt8]? {
        var input = KeyData()
        input.key = key
        input.keyInfo.dataSize = size
        input.data8 = Self.cmdReadBytes
        guard let out = call(&input), out.result == 0 else { return nil }
        return withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(size))) }
    }

    private func indexKey(_ index: UInt32) -> String? {
        var input = KeyData()
        input.data8 = Self.cmdReadIndex
        input.data32 = index
        guard let out = call(&input), out.result == 0 else { return nil }
        let name = Self.fourCCString(out.key)
        return name.count == 4 ? name : nil
    }

    private func value(_ name: String) -> (type: String, value: Double)? {
        let key = Self.fourCC(name)
        guard let info = keyInfo(key) else { return nil }
        let type = Self.fourCCString(info.keyInfo.dataType)
        guard let bytes = rawValue(key, size: info.keyInfo.dataSize) else { return nil }
        guard let v = Self.decode(type: type, bytes: bytes) else { return nil }
        return (type, v)
    }

    private static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch (type, bytes.count) {
        case ("flt ", 4):
            return Double(bytes.withUnsafeBytes { $0.load(as: Float32.self) })
        case ("sp78", 2):
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256.0
        case ("fpe2", 2):
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4.0
        case ("ui16", 2):
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case ("ui8 ", 1):
            return Double(bytes[0])
        default:
            return nil
        }
    }

    // MARK: Discovery

    /// One pass over the key space, ~0.5 s, cached per machine afterwards.
    private func discover() -> Discovery? {
        guard isOpen else { return nil }

        let cacheKey = "vitals.smc.discovery.v2.\(Self.hardwareModel())"
        if let cached = UserDefaults.standard.dictionary(forKey: cacheKey),
           let performance = cached["p"] as? [String], !performance.isEmpty {
            return Discovery(pKeys: performance,
                             eKeys: cached["e"] as? [String] ?? [],
                             gpuKeys: cached["gpu"] as? [String] ?? [],
                             ssdKeys: cached["ssd"] as? [String] ?? [],
                             powerKey: (cached["power"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                             fanCount: cached["fans"] as? Int ?? 0)
        }

        var pTemps: [String] = []
        var eTemps: [String] = []
        var gpuTemps: [String] = []
        var ssdTemps: [String] = []
        var powerKey: String?
        var fanCount = 0

        let total = 1400
        for i in 0..<total {
            guard let name = indexKey(UInt32(i)) else { continue }
            guard let info = keyInfo(Self.fourCC(name)) else { continue }
            let type = Self.fourCCString(info.keyInfo.dataType)
            guard type == "flt " || type == "sp78" else { continue }
            guard let bytes = rawValue(Self.fourCC(name), size: info.keyInfo.dataSize) else { continue }
            guard let v = Self.decode(type: type, bytes: bytes) else { continue }

            if name.hasPrefix("Tp") {
                if v > 5, v < 125, pTemps.count < 12 { pTemps.append(name) }
            } else if name.hasPrefix("Te") {
                if v > 5, v < 125, eTemps.count < 12 { eTemps.append(name) }
            } else if name.hasPrefix("Tg") {
                if v > 5, v < 125, gpuTemps.count < 8 { gpuTemps.append(name) }
            } else if name.hasPrefix("TH0") {
                if v > 5, v < 125, ssdTemps.count < 3 { ssdTemps.append(name) }
            } else if name == "PSTR" {
                powerKey = name
            }
        }

        // Intel-era fallbacks when the cluster keys are absent.
        if pTemps.isEmpty && eTemps.isEmpty {
            pTemps = ["TC0P", "TC0D", "TC0E", "TC0F", "TC0H"].filter { self.value($0) != nil }
        }
        if gpuTemps.isEmpty {
            gpuTemps = ["TG0D", "TG0P", "TG0E"].filter { self.value($0) != nil }
        }
        if ssdTemps.isEmpty {
            ssdTemps = ["TH0x", "TH0a"].filter { self.value($0) != nil }
        }

        if let fans = value("FNum") { fanCount = Int(fans.value) }

        let result = Discovery(pKeys: pTemps, eKeys: eTemps, gpuKeys: gpuTemps, ssdKeys: ssdTemps,
                               powerKey: powerKey, fanCount: max(0, min(fanCount, 4)))
        UserDefaults.standard.set(["p": result.pKeys, "e": result.eKeys, "gpu": result.gpuKeys,
                                   "ssd": result.ssdKeys, "power": result.powerKey ?? "",
                                   "fans": result.fanCount], forKey: cacheKey)
        return result
    }

    private static func hardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf).replacingOccurrences(of: " ", with: "")
    }

    // MARK: Sampling

    func sample() -> SensorsSample {
        var s = SensorsSample()
        guard isOpen else { return s }

        if discovered == nil { discovered = discover() }
        guard let d = discovered, !d.pKeys.isEmpty || !d.eKeys.isEmpty else { return s }

        let pValues = d.pKeys.compactMap { self.value($0)?.value }.filter { $0 > 0 }
        let eValues = d.eKeys.compactMap { self.value($0)?.value }.filter { $0 > 0 }
        let gpuValues = d.gpuKeys.compactMap { self.value($0)?.value }.filter { $0 > 0 }
        let ssdValues = d.ssdKeys.compactMap { self.value($0)?.value }.filter { $0 > 0 }

        s.available = !pValues.isEmpty || !eValues.isEmpty
        s.pTemp = pValues.max() ?? 0
        s.eTemp = eValues.max() ?? 0
        s.cpuTemp = max(s.pTemp, s.eTemp)
        s.gpuTemp = gpuValues.max() ?? 0
        s.ssdTemp = ssdValues.max() ?? 0

        if let pk = d.powerKey, let p = value(pk)?.value, p > 0, p < 500 {
            s.power = p
        }

        for i in 0..<d.fanCount {
            guard let rpm = value("F\(i)Ac")?.value else { continue }
            let minRPM = value("F\(i)Mn")?.value ?? 0
            let maxRPM = value("F\(i)Mx")?.value ?? 0
            s.fans.append(FanInfo(name: d.fanCount > 1 ? "风扇 \(i + 1)" : "风扇",
                                  rpm: rpm, minRPM: minRPM, maxRPM: maxRPM))
        }

        return s
    }
}
