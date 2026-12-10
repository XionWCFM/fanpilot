import Foundation

public struct Status: Codable, Equatable {
    public var updatedAt: Date
    public var cpuTemp: Double?
    public var profile: String
    public var mode: ProfileMode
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

    public func isFresh(interval: Double, now: Date = Date()) -> Bool {
        now.timeIntervalSince(updatedAt) < max(10, interval * 5)
    }
}

public enum StatusStore {
    public static let url = URL(fileURLWithPath: "/var/run/fanpilot.status.json")

    public static func load() -> Status? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder.fanpilot.decode(Status.self, from: $0) }
    }

    public static func save(_ status: Status) {
        guard (try? JSONEncoder.compact.encode(status).write(to: url, options: .atomic)) != nil else { return }
        chmod(url.path, 0o644)
    }
}

public func modificationTime(_ path: String) -> Int? {
    var st = stat()
    return stat(path, &st) == 0 ? st.st_mtimespec.tv_sec * 1_000_000_000 + st.st_mtimespec.tv_nsec : nil
}
