import Foundation
import IOKit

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

private let readBytes: UInt8 = 5, writeBytes: UInt8 = 6, readIndex: UInt8 = 8, readKeyInfo: UInt8 = 9

private enum DataType {
    static let ui8 = SMC.fourCC("ui8 "), ui16 = SMC.fourCC("ui16"), ui32 = SMC.fourCC("ui32"), flt = SMC.fourCC("flt ")
    static let fpe2 = SMC.fourCC("fpe2"), sp78 = SMC.fourCC("sp78"), sp87 = SMC.fourCC("sp87"), sp96 = SMC.fourCC("sp96")
    static let spb4 = SMC.fourCC("spb4"), spf0 = SMC.fourCC("spf0")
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

    public func has(_ key: String) -> Bool { (try? keyInfo(Self.fourCC(key), key)) != nil }

    public func number(_ key: String) -> Double? {
        let code = Self.fourCC(key)
        guard let info = try? keyInfo(code, key) else { return nil }
        var input = SMCParam()
        input.key = code
        input.keyInfo.dataSize = info.dataSize
        input.data8 = readBytes
        guard let out = try? call(&input, key) else { return nil }
        let b = out.bytes
        let u16 = UInt16(b.0) << 8 | UInt16(b.1)
        let s16 = Double(Int16(bitPattern: u16))
        switch info.dataType {
        case DataType.ui8: return Double(b.0)
        case DataType.ui16: return Double(u16)
        case DataType.ui32: return Double(UInt32(b.0) << 24 | UInt32(b.1) << 16 | UInt32(b.2) << 8 | UInt32(b.3))
        case DataType.flt: return Double(withUnsafeBytes(of: b) { $0.loadUnaligned(as: Float.self) })
        case DataType.fpe2: return Double(u16) / 4
        case DataType.sp78: return s16 / 256
        case DataType.sp87: return s16 / 128
        case DataType.sp96: return s16 / 64
        case DataType.spb4: return s16 / 16
        case DataType.spf0: return s16
        default: return nil
        }
    }

    public func write(_ key: String, bytes: [UInt8]) throws {
        let code = Self.fourCC(key)
        var input = SMCParam()
        input.key = code
        input.keyInfo.dataSize = try keyInfo(code, key).dataSize
        input.data8 = writeBytes
        withUnsafeMutableBytes(of: &input.bytes) { $0.copyBytes(from: bytes.prefix(32)) }
        _ = try call(&input, key)
    }

    public func write(_ key: String, number: Double) throws {
        let type = try keyInfo(Self.fourCC(key), key).dataType
        switch type {
        case DataType.flt: try write(key, bytes: withUnsafeBytes(of: Float(number)) { Array($0) })
        case DataType.fpe2:
            let v = UInt16(max(0, min(16383, number)) * 4)
            try write(key, bytes: [UInt8(v >> 8), UInt8(v & 0xff)])
        case DataType.ui8: try write(key, bytes: [UInt8(max(0, min(255, number)))])
        default: throw SMCError.unsupportedType(key, Self.string(type))
        }
    }

    public func allKeys() -> [String] {
        (0..<Int(number("#KEY") ?? 0)).compactMap { i in
            var input = SMCParam()
            input.data8 = readIndex
            input.data32 = UInt32(i)
            return (try? call(&input, "#\(i)")).map { Self.string($0.key) }
        }
    }

    private func keyInfo(_ code: UInt32, _ key: String) throws -> SMCParam.KeyInfo {
        if let cached = infoCache[code] { return cached }
        var input = SMCParam()
        input.key = code
        input.data8 = readKeyInfo
        let out = try call(&input, key)
        guard out.keyInfo.dataSize > 0 else { throw SMCError.keyNotFound(key) }
        infoCache[code] = out.keyInfo
        return out.keyInfo
    }

    private func call(_ input: inout SMCParam, _ key: @autoclosure () -> String) throws -> SMCParam {
        var output = SMCParam()
        var outSize = MemoryLayout<SMCParam>.stride
        let r = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCParam>.stride, &output, &outSize)
        guard r == kIOReturnSuccess else { throw SMCError.callFailed(key(), r) }
        if output.result == 0x84 { throw SMCError.keyNotFound(key()) }
        guard output.result == 0 else { throw SMCError.smcRejected(key(), output.result) }
        return output
    }

    static func fourCC(_ s: String) -> UInt32 { s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }

    static func string(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}
