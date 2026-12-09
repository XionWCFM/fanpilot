import Foundation

public struct FanInfo: Codable, Equatable {
    public var id: Int
    public var rpm: Double
    public var minRPM: Double
    public var maxRPM: Double
    public var targetRPM: Double
    public var manual: Bool
}

/// 팬 읽기/쓰기. 쓰기는 root 권한이 필요하다.
///
/// Apple Silicon(M1~M4)은 `Ftst=1`로 thermalmonitord의 제어를 해제한 뒤 `F{n}Md=1`(수동)로 바꿔야
/// `F{n}Tg`(목표 RPM)가 적용된다. M5 이후는 `Ftst` 없이 바로 모드를 바꿀 수 있다.
/// Intel은 `F{n}Md` 또는 `FS! ` 비트마스크를 쓴다.
public final class Fans {
    private let smc: SMC
    public let count: Int
    private let modeKeyLower: Bool

    public init(smc: SMC) {
        self.smc = smc
        count = Int(smc.number("FNum") ?? 0)
        modeKeyLower = (try? smc.read("F0md")) != nil
    }

    private func modeKey(_ id: Int) -> String { modeKeyLower ? "F\(id)md" : "F\(id)Md" }

    public func info(_ id: Int) -> FanInfo {
        FanInfo(
            id: id,
            rpm: smc.number("F\(id)Ac") ?? 0,
            minRPM: smc.number("F\(id)Mn") ?? 0,
            maxRPM: smc.number("F\(id)Mx") ?? 0,
            targetRPM: smc.number("F\(id)Tg") ?? 0,
            manual: isManual(id)
        )
    }

    public func all() -> [FanInfo] { (0..<count).map(info) }

    public func isManual(_ id: Int) -> Bool {
        if let m = smc.number(modeKey(id)) { return m == 1 }
        if let mask = smc.number("FS! ") { return (Int(mask) >> id) & 1 == 1 }
        return false
    }

    /// 팬을 수동 모드로 두고 목표 RPM을 기록한다. 최소/최대 범위로 자동 보정된다.
    public func setRPM(_ id: Int, _ rpm: Double) throws {
        let fan = info(id)
        let clamped = max(fan.minRPM, min(fan.maxRPM > 0 ? fan.maxRPM : rpm, rpm))
        if !fan.manual { try enterManual(id) }
        try smc.write("F\(id)Tg", number: clamped)
    }

    /// 모든 팬을 시스템 자동 제어로 되돌린다.
    public func restoreAuto() throws {
        for id in 0..<count {
            if (try? smc.read(modeKey(id))) != nil {
                try? retry(5) { try self.smc.write(self.modeKey(id), bytes: [0]) }
            }
        }
        if let ftst = smc.number("Ftst"), ftst != 0 {
            try retry(10) { try self.smc.write("Ftst", bytes: [0]) }
        }
        if let mask = smc.number("FS! "), mask != 0 {
            try smc.write("FS! ", bytes: [0, 0])
        }
    }

    private func enterManual(_ id: Int) throws {
        let key = modeKey(id)
        guard (try? smc.read(key)) != nil else {
            // Intel 구형: FS! 비트마스크
            let mask = UInt16(smc.number("FS! ") ?? 0) | UInt16(1 << id)
            try smc.write("FS! ", bytes: [UInt8(mask >> 8), UInt8(mask & 0xff)])
            return
        }
        // M5 / Intel: 바로 전환되는 경우
        if (try? smc.write(key, bytes: [1])) != nil { return }
        // M1~M4: Ftst로 thermalmonitord 제어를 해제한 뒤 재시도
        guard smc.number("Ftst") != nil else { throw SMCError.smcRejected(key, 0) }
        if smc.number("Ftst") != 1 {
            try retry(50) { try self.smc.write("Ftst", bytes: [1]) }
            Thread.sleep(forTimeInterval: 3) // thermalmonitord가 제어를 놓을 때까지 대기
        }
        try retry(100, delay: 0.1) { try self.smc.write(key, bytes: [1]) }
    }

    private func retry(_ attempts: Int, delay: TimeInterval = 0.05, _ body: () throws -> Void) throws {
        var lastError: Error?
        for _ in 0..<attempts {
            do { try body(); return } catch {
                if case SMCError.callFailed(_, kIOReturnNotPrivileged) = error { throw error } // 재시도 무의미
                lastError = error
                Thread.sleep(forTimeInterval: delay)
            }
        }
        throw lastError!
    }
}
