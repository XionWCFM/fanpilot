import Foundation

public final class CPUTemperature {
    public let keys: [String]
    private let smc: SMC

    public init(smc: SMC) {
        self.smc = smc
        let known = Self.knownKeys(for: Self.chipGeneration()).filter { Self.valid(smc.number($0)) }
        keys = !known.isEmpty ? known : smc.allKeys().filter { k in
            (k.hasPrefix("Tp") || k.hasPrefix("Te") || (k.hasPrefix("TC") && k.hasSuffix("C"))) && Self.valid(smc.number(k))
        }
    }

    public func average() -> Double? {
        var sum = 0.0, n = 0.0
        for k in keys { if let v = smc.number(k), Self.valid(v) { sum += v; n += 1 } }
        return n > 0 ? sum / n : nil
    }

    public func readings() -> [(key: String, celsius: Double)] {
        keys.compactMap { k in smc.number(k).map { (k, $0) } }
    }

    static func valid(_ v: Double?) -> Bool { v.map { $0 > 5 && $0 < 130 } ?? false }

    static func chipGeneration() -> Int {
        var buf = [CChar](repeating: 0, count: 128), size = buf.count
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        let brand = String(cString: buf)
        guard brand.hasPrefix("Apple M"), let n = Int(String(brand.dropFirst(7).prefix(1))) else { return 0 }
        return n
    }

    static func knownKeys(for generation: Int) -> [String] {
        switch generation {
        case 1: return ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"]
        case 2: return ["Tp1h", "Tp1t", "Tp1p", "Tp1l", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"]
        case 3: return ["Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E",
                        "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
        case 4: return ["Te05", "Te0S", "Te09", "Te0H", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
        case 5: return ["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Tp0O", "Tp0R", "Tp0U", "Tp0X",
                        "Tp0a", "Tp0d", "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y"]
        case 0: return ["TC0P", "TC0D", "TC0E", "TC0F"] + (1...16).map { "TC\(String($0, radix: 17).uppercased())C" }
        default: return []
        }
    }
}
