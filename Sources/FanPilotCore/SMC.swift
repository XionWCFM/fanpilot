import Foundation
import IOKit

/// AppleSMC 커널 드라이버와 통신하는 최소 래퍼.
/// 읽기는 일반 사용자 권한으로 가능하고, 쓰기(팬 제어)는 root 권한이 필요하다.
/// 구조체 레이아웃은 커널의 SMCParamStruct와 정확히 일치해야 한다.
public enum SMCError: Error, CustomStringConvertible {
    case serviceNotFound
    case openFailed(kern_return_t)
    case keyNotFound(String)
    case callFailed(String, kern_return_t)
    case smcRejected(String, UInt8)
    case unsupportedType(String, String)

    public var description: String {
        switch self {
        case .serviceNotFound: return L("AppleSMC service not found", "AppleSMC 서비스를 찾을 수 없습니다")
        case .openFailed(let r): return L("Failed to connect to AppleSMC", "AppleSMC 연결 실패") + " (0x\(String(r, radix: 16)))"
        case .keyNotFound(let k): return L("SMC key not found: ", "SMC 키 없음: ") + k
        case .callFailed(let k, let r):
            let hint = r == kIOReturnNotPrivileged ? L(" — root privileges required (sudo)", " — root 권한이 필요합니다 (sudo)") : ""
            return L("SMC call failed", "SMC 호출 실패") + " [\(k)] (0x\(String(UInt32(bitPattern: r), radix: 16)))\(hint)"
        case .smcRejected(let k, let c): return L("SMC rejected the request", "SMC가 요청을 거부함") + " [\(k)] (code 0x\(String(c, radix: 16)))"
        case .unsupportedType(let k, let t): return L("Unsupported data type", "지원하지 않는 데이터 타입") + " [\(k)]: \(t)"
        }
    }
}

private typealias SMCBytes = (
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
)

private struct SMCParam {
    struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
    struct PLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    struct KeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0, dataAttributes: UInt8 = 0 }

    var key: UInt32 = 0
    var vers = Version()
    var pLimit = PLimit()
    var keyInfo = KeyInfo()
    var padding: UInt16 = 0
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: SMCBytes = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                           0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

private enum SMCCommand: UInt8 {
    case readBytes = 5, writeBytes = 6, readIndex = 8, readKeyInfo = 9
}

/// SMC에서 읽은 원시 값과 해석 결과.
public struct SMCValue {
    public let key: String
    public let type: String
    public let bytes: [UInt8]

    /// 숫자형 타입을 Double로 해석한다. 모르는 타입이면 nil.
    public var number: Double? {
        let b = bytes
        func u16() -> Double { Double(UInt16(b[0]) << 8 | UInt16(b[1])) }
        func s16() -> Double { Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) }
        switch type {
        case "ui8 ": return Double(b[0])
        case "ui16": return u16()
        case "ui32": return Double(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        case "flt ": return b.count >= 4 ? Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }) : nil
        case "fpe2": return u16() / 4
        case "sp78": return s16() / 256
        case "sp87": return s16() / 128
        case "sp96": return s16() / 64
        case "spb4": return s16() / 16
        case "spf0": return s16()
        default: return nil
        }
    }
}

public final class SMC {
    private var connection: io_connect_t = 0
    private var infoCache: [UInt32: SMCParam.KeyInfo] = [:]

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw SMCError.serviceNotFound }
        defer { IOObjectRelease(service) }
        let r = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard r == kIOReturnSuccess else { throw SMCError.openFailed(r) }
    }

    deinit { IOServiceClose(connection) }

    // MARK: 읽기

    public func read(_ key: String) throws -> SMCValue {
        let code = Self.fourCC(key)
        let info = try keyInfo(code, key)
        var input = SMCParam()
        input.key = code
        input.keyInfo.dataSize = info.dataSize
        input.data8 = SMCCommand.readBytes.rawValue
        let output = try call(&input, key)
        let size = min(Int(info.dataSize), 32)
        let all = withUnsafeBytes(of: output.bytes) { Array($0) }
        return SMCValue(key: key, type: Self.string(info.dataType), bytes: Array(all.prefix(size)))
    }

    /// 키가 없거나 해석 불가하면 nil.
    public func number(_ key: String) -> Double? {
        (try? read(key))?.number
    }

    // MARK: 쓰기 (root 필요)

    public func write(_ key: String, bytes: [UInt8]) throws {
        let code = Self.fourCC(key)
        let info = try keyInfo(code, key)
        var input = SMCParam()
        input.key = code
        input.keyInfo.dataSize = info.dataSize
        input.data8 = SMCCommand.writeBytes.rawValue
        var padded = bytes + Array(repeating: 0, count: max(0, 32 - bytes.count))
        padded = Array(padded.prefix(32))
        withUnsafeMutableBytes(of: &input.bytes) { $0.copyBytes(from: padded) }
        _ = try call(&input, key)
    }

    /// 키의 타입에 맞춰 숫자를 기록한다 (flt / fpe2 / ui8).
    public func write(_ key: String, number: Double) throws {
        let type = try read(key).type
        switch type {
        case "flt ": try write(key, bytes: withUnsafeBytes(of: Float(number)) { Array($0) })
        case "fpe2":
            let v = UInt16(max(0, min(16383, number)) * 4)
            try write(key, bytes: [UInt8(v >> 8), UInt8(v & 0xff)])
        case "ui8 ": try write(key, bytes: [UInt8(max(0, min(255, number)))])
        default: throw SMCError.unsupportedType(key, type)
        }
    }

    // MARK: 키 열거 (센서 탐색용)

    public func allKeys() -> [String] {
        guard let count = number("#KEY") else { return [] }
        var keys: [String] = []
        keys.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            var input = SMCParam()
            input.data8 = SMCCommand.readIndex.rawValue
            input.data32 = UInt32(i)
            if let out = try? call(&input, "#\(i)") { keys.append(Self.string(out.key)) }
        }
        return keys
    }

    // MARK: 내부

    private func keyInfo(_ code: UInt32, _ key: String) throws -> SMCParam.KeyInfo {
        if let cached = infoCache[code] { return cached }
        var input = SMCParam()
        input.key = code
        input.data8 = SMCCommand.readKeyInfo.rawValue
        let out = try call(&input, key)
        guard out.keyInfo.dataSize > 0 else { throw SMCError.keyNotFound(key) }
        infoCache[code] = out.keyInfo
        return out.keyInfo
    }

    private func call(_ input: inout SMCParam, _ key: String) throws -> SMCParam {
        var output = SMCParam()
        var outSize = MemoryLayout<SMCParam>.stride
        let r = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCParam>.stride, &output, &outSize)
        guard r == kIOReturnSuccess else { throw SMCError.callFailed(key, r) }
        if output.result == 0x84 { throw SMCError.keyNotFound(key) }
        guard output.result == 0 else { throw SMCError.smcRejected(key, output.result) }
        return output
    }

    static func fourCC(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func string(_ code: UInt32) -> String {
        let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((code >> UInt32($0)) & 0xff))) }
        return String(chars)
    }
}
