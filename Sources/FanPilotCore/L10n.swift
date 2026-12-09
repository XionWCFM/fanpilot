import Foundation

/// 표시 언어. 기본은 영어.
public enum Language: String, Codable, CaseIterable, Identifiable {
    case en, ko

    public var id: String { rawValue }

    /// 언어 선택 메뉴에 쓰는 이름 (항상 그 언어 자체로 표기)
    public var displayName: String {
        switch self {
        case .en: return "English"
        case .ko: return "한국어"
        }
    }

    /// "ko", "ko_KR", "ko-KR", "korean", "EN" 같은 표기를 너그럽게 받아들인다.
    public init?(code: String) {
        let c = code.lowercased()
        if c.hasPrefix("ko") { self = .ko } else if c.hasPrefix("en") { self = .en } else { return nil }
    }
}

/// 다국어 처리.
///
/// 번역 파일을 따로 두지 않고, 문장이 쓰이는 자리에 `L("English", "한국어")`로 두 언어를 나란히 적는다.
/// CLI 바이너리가 /usr/local/bin에 단독으로 복사되므로 리소스 번들(.lproj)에 의존하지 않기 위해서다.
public enum L10n {
    /// 현재 표시 언어
    public private(set) static var language: Language = environmentLanguage ?? .en

    /// `FANPILOT_LANG=ko` 처럼 환경변수로 지정하면 설정 파일보다 우선한다.
    public static var environmentLanguage: Language? {
        ProcessInfo.processInfo.environment["FANPILOT_LANG"].flatMap(Language.init(code:))
    }

    /// 설정 파일의 language를 적용한다. 설정이 없으면 영어.
    public static func use(_ config: Config?) {
        language = environmentLanguage ?? config?.language ?? .en
    }

    /// 테스트와 특수한 경우를 위한 직접 지정
    public static func set(_ lang: Language) { language = lang }
}

/// 현재 언어에 맞는 문장을 고른다. 예: `L("Fan speed", "팬 속도")`
public func L(_ en: String, _ ko: String) -> String {
    L10n.language == .ko ? ko : en
}

/// 일시 전환의 남은 시간. 예: "15s left", "1h 30m left" / "15초 남음", "1시간 30분 남음"
public func formatRemaining(_ until: Date?, now: Date = Date()) -> String {
    guard let until else { return L("until turned off", "해제할 때까지") }
    let seconds = Int(ceil(until.timeIntervalSince(now)))
    guard seconds > 0 else { return L("expired", "만료") }
    if seconds < 60 { return L("\(seconds)s left", "\(seconds)초 남음") }
    let minutes = Int(ceil(Double(seconds) / 60))
    let h = minutes / 60, m = minutes % 60
    switch (h, m) {
    case (0, _): return L("\(m)m left", "\(m)분 남음")
    case (_, 0): return L("\(h)h left", "\(h)시간 남음")
    default: return L("\(h)h \(m)m left", "\(h)시간 \(m)분 남음")
    }
}
