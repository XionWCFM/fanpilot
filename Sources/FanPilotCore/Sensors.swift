import Foundation

/// CPU 평균 온도를 계산한다.
/// 칩 세대(M1~M5, Intel)별로 알려진 CPU 코어 온도 SMC 키를 쓰고,
/// 목록에 맞는 키가 없으면 SMC 전체를 훑어 CPU로 보이는 키를 자동으로 찾는다.
public final class CPUTemperature {
    public let keys: [String]
    private let smc: SMC

    public init(smc: SMC) {
        self.smc = smc
        let known = Self.knownKeys(for: Self.chipGeneration()).filter { Self.valid(smc.number($0)) }
        if !known.isEmpty {
            keys = known
        } else {
            // 알 수 없는 칩: Tp*/Te*/Tf* (Apple Silicon) 또는 TC*C (Intel) 중 값이 정상인 키
            keys = smc.allKeys().filter { k in
                (k.hasPrefix("Tp") || k.hasPrefix("Te") || (k.hasPrefix("TC") && k.hasSuffix("C")))
                    && Self.valid(smc.number(k))
            }
        }
    }

    /// 현재 CPU 평균 온도(°C). 읽을 수 있는 센서가 없으면 nil.
    public func average() -> Double? {
        let values = keys.compactMap { smc.number($0) }.filter { Self.valid($0) }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    public func readings() -> [(key: String, celsius: Double)] {
        keys.compactMap { k in smc.number(k).map { (k, $0) } }
    }

    static func valid(_ v: Double?) -> Bool {
        guard let v else { return false }
        return v > 5 && v < 130
    }

    /// "Apple M4 Pro" → 4, Intel → 0
    static func chipGeneration() -> Int {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        let brand = String(cString: buf)
        guard brand.hasPrefix("Apple M"), let n = Int(String(brand.dropFirst(7).prefix(1))) else { return 0 }
        return n
    }

    // 출처: exelban/stats (MIT) 센서 목록을 기준으로 함
    static func knownKeys(for generation: Int) -> [String] {
        switch generation {
        case 1: return ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"]
        case 2: return ["Tp1h", "Tp1t", "Tp1p", "Tp1l", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"]
        case 3: return ["Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E",
                        "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
        case 4: return ["Te05", "Te0S", "Te09", "Te0H", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
        case 5: return ["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Tp0O", "Tp0R", "Tp0U", "Tp0X",
                        "Tp0a", "Tp0d", "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y"]
        case 0: return ["TC0P", "TC0D", "TC0E", "TC0F"] + (1...16).map { "TC\($0 < 10 ? String($0) : String(UnicodeScalar(55 + $0)!))C" }
        default: return []
        }
    }
}
