import Foundation

/// 팬 커브의 한 점: "CPU 평균이 temp°C면 최대 RPM의 percent%".
public struct CurvePoint: Codable, Equatable, Hashable {
    public var temp: Double
    public var percent: Double
    public init(temp: Double, percent: Double) { self.temp = temp; self.percent = percent }
}

public enum ProfileMode: String, Codable, CaseIterable {
    /// macOS 기본 제어에 맡김
    case auto
    /// CPU 평균 온도 → 팬 속도 그래프
    case curve
    /// 온도와 상관없이 고정 RPM
    case fixed
}

/// 하나의 팬 규칙("트랙"). 예: 평소(커브), 회의(3000rpm 고정), 게임(최대).
public struct Profile: Codable, Equatable, Identifiable {
    public var name: String
    public var mode: ProfileMode
    public var curve: [CurvePoint]
    public var rpm: Double
    /// 전역 단축키. 예: "ctrl+opt+cmd+m". 누르면 이 프로필로 잠시 전환/해제(토글)한다.
    public var hotkey: String?

    public var id: String { name }

    enum CodingKeys: String, CodingKey { case name, mode, curve, rpm, hotkey }

    public init(name: String, mode: ProfileMode, curve: [CurvePoint] = [], rpm: Double = 0, hotkey: String? = nil) {
        self.name = name; self.mode = mode; self.curve = curve; self.rpm = rpm; self.hotkey = hotkey
    }

    // 손으로 편집한 설정에서 빠진 필드를 허용
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        mode = try c.decode(ProfileMode.self, forKey: .mode)
        curve = try c.decodeIfPresent([CurvePoint].self, forKey: .curve) ?? []
        rpm = try c.decodeIfPresent(Double.self, forKey: .rpm) ?? 0
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey)
    }

    // 사람이 읽기 쉽도록 의미 있는 필드만 저장
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(mode, forKey: .mode)
        if !curve.isEmpty { try c.encode(curve, forKey: .curve) }
        if rpm > 0 { try c.encode(rpm, forKey: .rpm) }
        try c.encodeIfPresent(hotkey, forKey: .hotkey)
    }

    /// 고정 RPM이 팬 최대치를 넘으면 "최대 속도"로 취급한다
    public static let maxRPMSentinel = 99999.0
}

/// 잠시 다른 프로필로 덮어쓰기 (회의 모드 등). until이 nil이면 해제할 때까지 유지.
public struct Override: Codable, Equatable {
    public var profile: String
    public var until: Date?
    public init(profile: String, until: Date? = nil) { self.profile = profile; self.until = until }
}

public struct Config: Codable, Equatable {
    /// 평소에 쓰는 프로필
    public var activeProfile: String
    /// 일시 전환 (단축키 / `fanpilot override`)
    public var override: Override?
    /// 제어 주기(초)
    public var intervalSeconds: Double
    /// 이 온도(°C) 이상이면 어떤 프로필이든 최대 속도. nil이면 비활성(설정 그대로 유지).
    public var emergencyTemp: Double?
    public var profiles: [Profile]
    /// 표시 언어 (CLI, 메뉴바 앱, 데몬 로그). 기본 영어.
    public var language: Language

    public init(activeProfile: String, override: Override? = nil, intervalSeconds: Double = 2,
                emergencyTemp: Double? = nil, profiles: [Profile], language: Language = .en) {
        self.activeProfile = activeProfile; self.override = override
        self.intervalSeconds = intervalSeconds; self.emergencyTemp = emergencyTemp; self.profiles = profiles
        self.language = language
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        activeProfile = try c.decode(String.self, forKey: .activeProfile)
        override = try c.decodeIfPresent(Override.self, forKey: .override)
        intervalSeconds = try c.decodeIfPresent(Double.self, forKey: .intervalSeconds) ?? 2
        emergencyTemp = try c.decodeIfPresent(Double.self, forKey: .emergencyTemp)
        profiles = try c.decode([Profile].self, forKey: .profiles)
        // 모르는 언어 코드가 들어와도 설정 전체가 깨지지 않도록 영어로 대체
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

    /// 지금 적용해야 할 프로필 (만료되지 않은 override 우선)
    public func effectiveProfile(now: Date = Date()) -> Profile? {
        if let o = override, o.until.map({ $0 > now }) ?? true, let p = profile(named: o.profile) { return p }
        return profile(named: activeProfile) ?? profiles.first
    }

    /// 설정 오류를 사람이 읽을 수 있는 문장으로 반환. 빈 배열이면 정상.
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
            if p.curve.contains(where: { $0.percent < 0 || $0.percent > 100 }) {
                errors.append(L("'\(p.name)': percent must be between 0 and 100", "'\(p.name)': percent는 0~100 사이여야 합니다"))
            }
            if let h = p.hotkey, Hotkey(h) == nil { errors.append(L("'\(p.name)': invalid hotkey '\(h)'", "'\(p.name)': 단축키 형식 오류 '\(h)'")) }
        }
        return errors
    }
}

// MARK: - 커브 계산

public enum FanCurve {
    /// 온도에 해당하는 팬 속도(%)를 선형 보간으로 구한다. 범위 밖은 양 끝 값을 유지.
    public static func percent(at temp: Double, _ points: [CurvePoint]) -> Double {
        let pts = points.sorted { $0.temp < $1.temp }
        guard let first = pts.first, let last = pts.last else { return 0 }
        if temp <= first.temp { return first.percent }
        if temp >= last.temp { return last.percent }
        for (a, b) in zip(pts, pts.dropFirst()) where temp <= b.temp {
            if b.temp == a.temp { return b.percent }
            return a.percent + (b.percent - a.percent) * (temp - a.temp) / (b.temp - a.temp)
        }
        return last.percent
    }

    /// 퍼센트 → RPM. 최대 RPM 기준이며 팬의 최소 RPM 아래로는 내려가지 않는다.
    public static func rpm(percent: Double, minRPM: Double, maxRPM: Double) -> Double {
        max(minRPM, min(maxRPM, maxRPM * percent / 100))
    }
}

// MARK: - 저장소

public enum ConfigStore {
    public static func defaultURL(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/FanPilot/config.json")
    }

    /// 파일이 없으면 기본 설정을 만들어 저장한다.
    public static func load(_ url: URL = defaultURL()) throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else {
            try save(.default, to: url)
            return .default
        }
        return try JSONDecoder.fanpilot.decode(Config.self, from: Data(contentsOf: url))
    }

    public static func save(_ config: Config, to url: URL = defaultURL()) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.fanpilot.encode(config).write(to: url, options: .atomic)
    }

    /// 읽고 → 수정하고 → 저장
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
    public static var fanpilot: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    public static var fanpilot: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
