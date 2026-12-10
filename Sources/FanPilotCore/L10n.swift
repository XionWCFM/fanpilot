import Foundation

public enum Language: String, Codable, CaseIterable, Identifiable {
    case en, ko

    public var id: String { rawValue }
    public var displayName: String { self == .ko ? "한국어" : "English" }

    public init?(code: String) {
        let c = code.lowercased()
        if c.hasPrefix("ko") { self = .ko } else if c.hasPrefix("en") { self = .en } else { return nil }
    }
}

public enum L10n {
    static let environment = ProcessInfo.processInfo.environment["FANPILOT_LANG"].flatMap(Language.init(code:))
    public private(set) static var language: Language = environment ?? .en

    public static func use(_ config: Config?) { language = environment ?? config?.language ?? .en }
    public static func set(_ lang: Language) { language = lang }
}

public func L(_ en: String, _ ko: String) -> String { L10n.language == .ko ? ko : en }

public func formatRemaining(_ until: Date?, now: Date = Date()) -> String {
    guard let until else { return L("until turned off", "해제할 때까지") }
    let seconds = Int(ceil(until.timeIntervalSince(now)))
    guard seconds > 0 else { return L("expired", "만료") }
    if seconds < 60 { return L("\(seconds)s left", "\(seconds)초 남음") }
    let minutes = (seconds + 59) / 60
    let h = minutes / 60, m = minutes % 60
    switch (h, m) {
    case (0, _): return L("\(m)m left", "\(m)분 남음")
    case (_, 0): return L("\(h)h left", "\(h)시간 남음")
    default: return L("\(h)h \(m)m left", "\(h)시간 \(m)분 남음")
    }
}
