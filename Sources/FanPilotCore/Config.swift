import Foundation

public struct CurvePoint: Codable, Equatable, Hashable {
    public var temp: Double
    public var percent: Double
    public init(temp: Double, percent: Double) { self.temp = temp; self.percent = percent }
}

public enum ProfileMode: String, Codable, CaseIterable { case auto, curve, fixed }

public struct Profile: Codable, Equatable, Identifiable {
    public static let maxRPMSentinel = 99999.0
    public var name: String
    public var mode: ProfileMode
    public var curve: [CurvePoint]
    public var rpm: Double
    public var hotkey: String?
    public var id: String { name }
    enum CodingKeys: String, CodingKey { case name, mode, curve, rpm, hotkey }

    public init(name: String, mode: ProfileMode, curve: [CurvePoint] = [], rpm: Double = 0, hotkey: String? = nil) {
        self.name = name; self.mode = mode; self.curve = curve; self.rpm = rpm; self.hotkey = hotkey
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        mode = try c.decode(ProfileMode.self, forKey: .mode)
        curve = try c.decodeIfPresent([CurvePoint].self, forKey: .curve) ?? []
        rpm = try c.decodeIfPresent(Double.self, forKey: .rpm) ?? 0
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey)
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(mode, forKey: .mode)
        if !curve.isEmpty { try c.encode(curve, forKey: .curve) }
        if rpm > 0 { try c.encode(rpm, forKey: .rpm) }
        try c.encodeIfPresent(hotkey, forKey: .hotkey)
    }
}

public struct Override: Codable, Equatable {
    public var profile: String
    public var until: Date?
    public init(profile: String, until: Date? = nil) { self.profile = profile; self.until = until }
    public func isLive(_ now: Date = Date()) -> Bool { until.map { $0 > now } ?? true }
}

public struct Config: Codable, Equatable {
    public var activeProfile: String
    public var override: Override?
    public var intervalSeconds: Double
    public var emergencyTemp: Double?
    public var profiles: [Profile]
    public var language: Language

    public init(activeProfile: String, override: Override? = nil, intervalSeconds: Double = 2,
                emergencyTemp: Double? = nil, profiles: [Profile], language: Language = .en) {
        self.activeProfile = activeProfile; self.override = override; self.intervalSeconds = intervalSeconds
        self.emergencyTemp = emergencyTemp; self.profiles = profiles; self.language = language
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        activeProfile = try c.decode(String.self, forKey: .activeProfile)
        override = try c.decodeIfPresent(Override.self, forKey: .override)
        intervalSeconds = try c.decodeIfPresent(Double.self, forKey: .intervalSeconds) ?? 2
        emergencyTemp = try c.decodeIfPresent(Double.self, forKey: .emergencyTemp)
        profiles = try c.decode([Profile].self, forKey: .profiles)
        language = (try? c.decodeIfPresent(String.self, forKey: .language)).flatMap { Language(code: $0) } ?? .en
    }

    public static let `default` = Config(
        activeProfile: "default",
        profiles: [
            Profile(name: "auto", mode: .auto),
            Profile(name: "default", mode: .curve, curve: [
                CurvePoint(temp: 45, percent: 0),
                CurvePoint(temp: 55, percent: 40),
                CurvePoint(temp: 65, percent: 55),
                CurvePoint(temp: 75, percent: 75),
                CurvePoint(temp: 85, percent: 100),
            ], hotkey: "ctrl+opt+cmd+1"),
            Profile(name: "meeting", mode: .fixed, rpm: 3000, hotkey: "ctrl+opt+cmd+m"),
            Profile(name: "max", mode: .fixed, rpm: Profile.maxRPMSentinel, hotkey: "ctrl+opt+cmd+0"),
        ]
    )

    public func profile(named name: String) -> Profile? {
        profiles.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public func liveOverride(_ now: Date = Date()) -> Override? {
        override.flatMap { $0.isLive(now) && profile(named: $0.profile) != nil ? $0 : nil }
    }

    public func effectiveProfile(now: Date = Date()) -> Profile? {
        liveOverride(now).flatMap { profile(named: $0.profile) } ?? profile(named: activeProfile) ?? profiles.first
    }

    @discardableResult
    public mutating func toggleOverride(_ name: String, until: Date?) -> Bool {
        if liveOverride()?.profile.caseInsensitiveCompare(name) == .orderedSame {
            override = nil
            return false
        }
        override = Override(profile: profile(named: name)?.name ?? name, until: until)
        return true
    }

    public func validate() -> [String] {
        var errors: [String] = []
        if profiles.isEmpty { errors.append(L("There are no profiles", "프로필이 하나도 없습니다")) }
        if profile(named: activeProfile) == nil {
            errors.append(L("activeProfile '\(activeProfile)' does not exist", "activeProfile '\(activeProfile)' 프로필이 없습니다"))
        }
        if let o = override, profile(named: o.profile) == nil {
            errors.append(L("override profile '\(o.profile)' does not exist", "override 프로필 '\(o.profile)'이 없습니다"))
        }
        if intervalSeconds < 0.5 { errors.append(L("intervalSeconds must be at least 0.5", "intervalSeconds는 0.5 이상이어야 합니다")) }
        var seen = Set<String>()
        for p in profiles {
            if !seen.insert(p.name.lowercased()).inserted { errors.append(L("Duplicate profile name: \(p.name)", "프로필 이름 중복: \(p.name)")) }
            if p.mode == .curve && p.curve.isEmpty { errors.append(L("'\(p.name)': curve has no points", "'\(p.name)': 커브 점이 없습니다")) }
            if p.mode == .fixed && p.rpm <= 0 { errors.append(L("'\(p.name)': rpm must be greater than 0", "'\(p.name)': rpm은 0보다 커야 합니다")) }
            if p.curve.contains(where: { !(0...100).contains($0.percent) }) {
                errors.append(L("'\(p.name)': percent must be between 0 and 100", "'\(p.name)': percent는 0~100 사이여야 합니다"))
            }
            if let h = p.hotkey, Hotkey(h) == nil { errors.append(L("'\(p.name)': invalid hotkey '\(h)'", "'\(p.name)': 단축키 형식 오류 '\(h)'")) }
        }
        return errors
    }
}

public enum FanCurve {
    public static func percent(at temp: Double, _ points: [CurvePoint]) -> Double {
        let pts = points.sorted { $0.temp < $1.temp }
        guard let first = pts.first else { return 0 }
        if temp <= first.temp { return first.percent }
        for (a, b) in zip(pts, pts.dropFirst()) where temp <= b.temp {
            return a.percent + (b.percent - a.percent) * (temp - a.temp) / (b.temp - a.temp)
        }
        return pts[pts.count - 1].percent
    }

    public static func rpm(percent: Double, minRPM: Double, maxRPM: Double) -> Double {
        max(minRPM, min(maxRPM, maxRPM * percent / 100))
    }
}

public enum ConfigStore {
    public static func defaultURL(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/FanPilot/config.json")
    }

    public static func read(_ url: URL) throws -> Config {
        try JSONDecoder.fanpilot.decode(Config.self, from: Data(contentsOf: url))
    }

    public static func load(_ url: URL = defaultURL()) throws -> Config {
        if FileManager.default.fileExists(atPath: url.path) { return try read(url) }
        try save(.default, to: url)
        return .default
    }

    public static func save(_ config: Config, to url: URL = defaultURL()) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.fanpilot.encode(config).write(to: url, options: .atomic)
    }

    @discardableResult
    public static func update(_ url: URL = defaultURL(), _ change: (inout Config) throws -> Void) throws -> Config {
        var c = try load(url)
        try change(&c)
        let errors = c.validate()
        guard errors.isEmpty else { throw ConfigError.invalid(errors) }
        try save(c, to: url)
        return c
    }
}

public enum ConfigError: Error, CustomStringConvertible {
    case invalid([String])
    case unknownProfile(String)
    public var description: String {
        switch self {
        case .invalid(let e): return L("Invalid config:", "설정 오류:") + "\n  - " + e.joined(separator: "\n  - ")
        case .unknownProfile(let n): return L("No such profile: '\(n)'", "프로필 '\(n)'이 없습니다")
        }
    }
}

extension JSONEncoder {
    public static let fanpilot: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let compact: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

extension JSONDecoder {
    public static let fanpilot: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
