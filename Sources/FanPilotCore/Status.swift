import Foundation

/// 데몬이 주기적으로 기록하는 현재 상태. GUI/CLI가 읽어서 보여준다.
public struct Status: Codable, Equatable {
    public var updatedAt: Date
    public var cpuTemp: Double?
    public var profile: String
    public var mode: ProfileMode
    /// override로 잠시 전환된 상태인지
    public var overridden: Bool
    public var overrideUntil: Date?
    public var fans: [FanInfo]
    public var emergency: Bool
    public var error: String?

    public init(updatedAt: Date, cpuTemp: Double?, profile: String, mode: ProfileMode, overridden: Bool,
                overrideUntil: Date?, fans: [FanInfo], emergency: Bool = false, error: String? = nil) {
        self.updatedAt = updatedAt; self.cpuTemp = cpuTemp; self.profile = profile; self.mode = mode
        self.overridden = overridden; self.overrideUntil = overrideUntil; self.fans = fans
        self.emergency = emergency; self.error = error
    }
}

public enum StatusStore {
    /// root 데몬이 쓰고 누구나 읽을 수 있는 위치
    public static let url = URL(fileURLWithPath: "/var/run/fanpilot.status.json")

    public static func load() -> Status? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.fanpilot.decode(Status.self, from: data)
    }

    public static func save(_ status: Status) {
        guard let data = try? JSONEncoder.fanpilot.encode(status) else { return }
        try? data.write(to: url, options: .atomic)
        chmod(url.path, 0o644)
    }

    /// 상태 파일이 최근에 갱신됐으면 데몬이 살아있다고 본다.
    public static func isFresh(_ s: Status, interval: Double = 2) -> Bool {
        Date().timeIntervalSince(s.updatedAt) < max(10, interval * 5)
    }
}
