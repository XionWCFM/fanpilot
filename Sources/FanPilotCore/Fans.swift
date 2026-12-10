import Foundation

public struct FanInfo: Codable, Equatable {
    public var id: Int
    public var rpm: Double
    public var minRPM: Double
    public var maxRPM: Double
    public var targetRPM: Double
    public var manual: Bool
}

public final class Fans {
    private let smc: SMC
    public let count: Int
    private let modeKeys: [String]

    public init(smc: SMC) {
        self.smc = smc
        count = Int(smc.number("FNum") ?? 0)
        let lower = smc.has("F0md")
        modeKeys = (0..<count).map { lower ? "F\($0)md" : "F\($0)Md" }
    }

    public func info(_ id: Int) -> FanInfo {
        FanInfo(id: id, rpm: smc.number("F\(id)Ac") ?? 0, minRPM: smc.number("F\(id)Mn") ?? 0,
                maxRPM: smc.number("F\(id)Mx") ?? 0, targetRPM: smc.number("F\(id)Tg") ?? 0, manual: isManual(id))
    }

    public func all() -> [FanInfo] { (0..<count).map(info) }

    private func isManual(_ id: Int) -> Bool {
        if let m = smc.number(modeKeys[id]) { return m == 1 }
        return smc.number("FS! ").map { (Int($0) >> id) & 1 == 1 } ?? false
    }

    public func setRPM(_ id: Int, _ rpm: Double, manual: Bool) throws {
        if !manual { try enterManual(id) }
        try smc.write("F\(id)Tg", number: rpm)
    }

    public func restoreAuto() throws {
        for key in modeKeys where smc.has(key) { try? retry(5) { try smc.write(key, bytes: [0]) } }
        if let ftst = smc.number("Ftst"), ftst != 0 { try retry(10) { try smc.write("Ftst", bytes: [0]) } }
        if let mask = smc.number("FS! "), mask != 0 { try smc.write("FS! ", bytes: [0, 0]) }
    }

    private func enterManual(_ id: Int) throws {
        let key = modeKeys[id]
        guard smc.has(key) else {
            let mask = UInt16(smc.number("FS! ") ?? 0) | UInt16(1 << id)
            return try smc.write("FS! ", bytes: [UInt8(mask >> 8), UInt8(mask & 0xff)])
        }
        if (try? smc.write(key, bytes: [1])) != nil { return }
        guard let ftst = smc.number("Ftst") else { throw SMCError.smcRejected(key, 0) }
        if ftst != 1 {
            try retry(50) { try smc.write("Ftst", bytes: [1]) }
            Thread.sleep(forTimeInterval: 3)
        }
        try retry(100, delay: 0.1) { try smc.write(key, bytes: [1]) }
    }

    private func retry(_ attempts: Int, delay: TimeInterval = 0.05, _ body: () throws -> Void) throws {
        for attempt in 1...attempts {
            do { return try body() } catch {
                if attempt == attempts { throw error }
                if case SMCError.callFailed(_, kIOReturnNotPrivileged) = error { throw error }
                Thread.sleep(forTimeInterval: delay)
            }
        }
    }
}
