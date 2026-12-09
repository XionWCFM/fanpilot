import FanPilotCore
import Foundation

var usage: String { L(usageEnglish, usageKorean) }

let usageEnglish = """
FanPilot — Mac fan control based on average CPU temperature

Usage: fanpilot <command> [arguments]

Status
  status [--json]                 CPU temperature, fan speed and the active profile
  sensors                         Temperature sensors used for the CPU average
  profiles                        List profiles (tracks)
  preview [profile]               Table of the rpm each temperature will produce

Switching profiles
  use <profile>                   Change the everyday profile
  override <profile> [--for 30m]  Switch to another profile for a while (e.g. meeting)
  override off                    End the temporary switch → back to the everyday profile
  toggle <profile> [--for 30m]    Turn off if active, otherwise switch (for hotkeys/Raycast)

Editing profiles
  fixed <profile> <rpm|max>       Create/update a fixed-rpm profile   e.g. fixed meeting 3000
  curve <profile> <temp:pct>...   Create/update a curve profile       e.g. curve default 50:30 60:50 80:100
  auto <profile>                  Create/update a macOS-automatic profile
  hotkey <profile> <key|none>     Set a global hotkey                 e.g. hotkey meeting ctrl+opt+cmd+m
  remove <profile>                Delete a profile
  emergency <temp|off>            Always run at full speed at/above this temperature (default off)
  language [en|ko]                Show or change the display language (default en)
  config [path|show]              Config file path/contents

Daemon (root)
  daemon [--config <path>]        Run the control loop (used by the LaunchDaemon)
  daemon --dry-run                Print decisions without touching the fans (no root needed)
  reset                           Immediately return fans to macOS automatic control
  install [--user <name>]         Install the daemon that starts at boot (sudo)
  uninstall                       Remove the daemon and restore automatic fan control (sudo)

Curve percentages are relative to the fan's maximum rpm. 0% means "leave it to macOS"
(the fan may stop at low temperatures).
Set FANPILOT_LANG=ko to override the language for a single command.
"""

let usageKorean = """
FanPilot — CPU 평균 온도 기반 맥북 팬 제어

사용법: fanpilot <명령> [인자]

상태
  status [--json]                 현재 CPU 온도, 팬 속도, 적용 중인 프로필
  sensors                         CPU 평균에 쓰이는 온도 센서 목록
  profiles                        프로필(트랙) 목록
  preview [프로필]                온도별로 실제 몇 rpm으로 돌지 표로 미리보기

프로필 전환
  use <프로필>                    평소에 쓸 프로필 변경
  override <프로필> [--for 30m]   잠시 다른 프로필로 전환 (예: 회의)
  override off                    일시 전환 해제 → 평소 프로필로 복귀
  toggle <프로필> [--for 30m]     켜져 있으면 해제, 아니면 전환 (단축키/Raycast용)

프로필 편집
  fixed <프로필> <rpm|max>        고정 RPM 프로필 생성/수정      예) fixed meeting 3000
  curve <프로필> <온도:퍼센트>... 커브 프로필 생성/수정          예) curve default 50:30 60:50 80:100
  auto <프로필>                   macOS 기본 제어 프로필 생성/수정
  hotkey <프로필> <키|none>       전역 단축키 지정               예) hotkey meeting ctrl+opt+cmd+m
  remove <프로필>                 프로필 삭제
  emergency <온도|off>            이 온도 이상이면 무조건 최대 속도 (기본 off)
  language [en|ko]                표시 언어 확인/변경 (기본 en)
  config [path|show]              설정 파일 경로/내용

데몬 (root)
  daemon [--config <경로>]        제어 루프 실행 (LaunchDaemon이 사용)
  daemon --dry-run                팬에 쓰지 않고 결정만 출력 (root 불필요)
  reset                           팬을 macOS 자동 제어로 즉시 복구
  install [--user <이름>]        부팅 시 자동 실행되는 데몬 설치 (sudo)
  uninstall                       데몬 제거 및 팬 자동 복구 (sudo)

커브의 퍼센트는 팬 최대 RPM 기준이며, 0%는 "macOS에 맡김"(저온에서 팬 정지 허용)입니다.
명령 하나만 다른 언어로 보려면 FANPILOT_LANG=en 처럼 지정하세요.
"""

// MARK: - 유틸

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

/// sudo로 실행돼도 실제 사용자의 설정 파일을 가리키도록 한다.
func userHome() -> String {
    if getuid() == 0, let u = ProcessInfo.processInfo.environment["SUDO_USER"], let pw = getpwnam(u) {
        return String(cString: pw.pointee.pw_dir)
    }
    return NSHomeDirectory()
}

var args = Array(CommandLine.arguments.dropFirst())

func takeOption(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}

func takeFlag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

let forOption = takeOption("--for")
let userOption = takeOption("--user")
let jsonFlag = takeFlag("--json")
let dryRunFlag = takeFlag("--dry-run")
let configURL = takeOption("--config").map { URL(fileURLWithPath: $0) }
    ?? ProcessInfo.processInfo.environment["FANPILOT_CONFIG"].map { URL(fileURLWithPath: $0) }
    ?? ConfigStore.defaultURL(home: userHome())

// 표시 언어는 설정 파일을 따른다. 파일이 없으면 만들지 않고 영어로 동작한다.
L10n.use((try? Data(contentsOf: configURL)).flatMap { try? JSONDecoder.fanpilot.decode(Config.self, from: $0) })

func update(_ change: (inout Config) throws -> Void) throws {
    try ConfigStore.update(configURL, change)
    // sudo로 수정했을 때 파일 소유자를 원래 사용자로 유지
    if getuid() == 0, let u = ProcessInfo.processInfo.environment["SUDO_USER"], let pw = getpwnam(u) {
        chown(configURL.path, pw.pointee.pw_uid, pw.pointee.pw_gid)
        chown(configURL.deletingLastPathComponent().path, pw.pointee.pw_uid, pw.pointee.pw_gid)
    }
}

/// "30m", "1h", "1h30m", "90s", "45" (분)
func parseDuration(_ s: String) throws -> TimeInterval {
    if let minutes = Double(s) { return minutes * 60 }
    var total: TimeInterval = 0, number = ""
    for ch in s.lowercased() {
        if ch.isNumber || ch == "." { number.append(ch); continue }
        guard let n = Double(number) else { throw durationError(s) }
        switch ch {
        case "h": total += n * 3600
        case "m": total += n * 60
        case "s": total += n
        default: throw durationError(s)
        }
        number = ""
    }
    guard number.isEmpty, total > 0 else { throw durationError(s) }
    return total
}

func durationError(_ s: String) -> CLIError {
    CLIError(L("Invalid duration: \(s) (e.g. 30m, 1h, 1h30m, 90s)", "기간 형식 오류: \(s) (예: 30m, 1h, 1h30m, 90s)"))
}

func requireProfile(_ c: Config, _ name: String) throws -> Profile {
    guard let p = c.profile(named: name) else { throw ConfigError.unknownProfile(name) }
    return p
}

func describe(_ p: Profile) -> String {
    let hk = p.hotkey.flatMap { Hotkey($0) }.map { "  [\($0.symbol)]" } ?? ""
    switch p.mode {
    case .auto: return L("macOS automatic", "macOS 자동") + hk
    case .fixed:
        return (p.rpm >= Profile.maxRPMSentinel ? L("fixed at max speed", "고정 최대 속도")
                                                : L("fixed \(Int(p.rpm)) rpm", "고정 \(Int(p.rpm)) rpm")) + hk
    case .curve:
        let pts = p.curve.sorted { $0.temp < $1.temp }.map { "\(Int($0.temp))°→\(Int($0.percent))%" }
        return L("curve ", "커브 ") + pts.joined(separator: " ") + hk
    }
}

var autoText: String { L("auto", "자동") }
var manualText: String { L("manual", "수동") }

// MARK: - 명령

func status(json: Bool) throws {
    let config = try ConfigStore.load(configURL)
    if let s = StatusStore.load(), StatusStore.isFresh(s, interval: config.intervalSeconds) {
        if json {
            print(String(data: try JSONEncoder.fanpilot.encode(s), encoding: .utf8)!)
            return
        }
        print(L("CPU avg   ", "CPU 평균  ") + (s.cpuTemp.map { String(format: "%.1f°C", $0) } ?? "-"))
        var line = L("Profile   ", "프로필    ") + "\(s.profile) — \(config.profile(named: s.profile).map(describe) ?? s.mode.rawValue)"
        if s.overridden { line += L("  (temporary, ", "  (일시 전환, ") + formatRemaining(s.overrideUntil) + ")" }
        print(line)
        for f in s.fans {
            print(L("Fan ", "팬 ") + "\(f.id)      \(Int(f.rpm)) rpm  ("
                  + L("target \(Int(f.targetRPM)), range ", "목표 \(Int(f.targetRPM)), 범위 ")
                  + "\(Int(f.minRPM))~\(Int(f.maxRPM)), \(f.manual ? manualText : autoText))")
        }
        if s.emergency { print("⚠️  " + L("Emergency temperature exceeded — full speed", "비상 온도 초과 — 최대 속도")) }
        if let e = s.error { print("⚠️  \(e)") }
        print(L("Daemon    running", "데몬      실행 중"))
        return
    }
    // 데몬이 없으면 직접 읽기만 한다
    let smc = try SMC()
    let temp = CPUTemperature(smc: smc).average()
    let fans = Fans(smc: smc).all()
    if json {
        let s = Status(updatedAt: Date(), cpuTemp: temp, profile: "-", mode: .auto, overridden: false,
                       overrideUntil: nil, fans: fans, error: "daemon not running")
        print(String(data: try JSONEncoder.fanpilot.encode(s), encoding: .utf8)!)
        return
    }
    print(L("CPU avg   ", "CPU 평균  ") + (temp.map { String(format: "%.1f°C", $0) } ?? "-"))
    for f in fans {
        print(L("Fan ", "팬 ") + "\(f.id)      \(Int(f.rpm)) rpm  (" + L("range ", "범위 ")
              + "\(Int(f.minRPM))~\(Int(f.maxRPM)), \(f.manual ? manualText : autoText))")
    }
    print(L("Daemon    not running — install: ./scripts/install.sh", "데몬      실행 중 아님 — 설치: ./scripts/install.sh"))
}

func run() throws {
    guard let cmd = args.first else { print(usage); return }
    let rest = Array(args.dropFirst())

    switch cmd {
    case "help", "-h", "--help":
        print(usage)

    case "status":
        try status(json: jsonFlag)

    case "sensors":
        let smc = try SMC()
        let sensor = CPUTemperature(smc: smc)
        for r in sensor.readings() { print("\(r.key)  \(String(format: "%.1f°C", r.celsius))") }
        print(L("Average  ", "평균  ") + (sensor.average().map { String(format: "%.1f°C", $0) } ?? "-")
              + L("  (\(sensor.keys.count) sensors)", "  (\(sensor.keys.count)개)"))

    case "profiles":
        let c = try ConfigStore.load(configURL)
        let effective = c.effectiveProfile()?.name
        for p in c.profiles {
            var mark = "  "
            if p.name == c.activeProfile { mark = "● " }
            if p.name == effective && p.name != c.activeProfile { mark = "▶ " }
            print("\(mark)\(p.name.padding(toLength: 12, withPad: " ", startingAt: 0)) \(describe(p))")
        }
        if let o = c.override, effective?.caseInsensitiveCompare(o.profile) == .orderedSame {
            print(L("\n▶ Temporarily using: \(o.profile) (\(formatRemaining(o.until))) — everyday: \(c.activeProfile)",
                    "\n▶ 일시 전환 중: \(o.profile) (\(formatRemaining(o.until))) — 평소: \(c.activeProfile)"))
        }

    case "preview":
        let c = try ConfigStore.load(configURL)
        let p = try rest.first.map { try requireProfile(c, $0) } ?? c.effectiveProfile()!
        guard let fan = Fans(smc: try SMC()).all().first else { throw CLIError(L("This Mac has no fans", "팬이 없는 기기입니다")) }
        print("\(p.name) — \(describe(p))   (" + L("fan range ", "팬 범위 ") + "\(Int(fan.minRPM))~\(Int(fan.maxRPM)) rpm)")
        for t in stride(from: 40.0, through: 100, by: 5) {
            let cmd = Decision.command(profile: p, temp: t, fan: fan, emergencyTemp: c.emergencyTemp, currentlyManual: false)
            let text: String
            switch cmd {
            case .auto: text = L("macOS automatic", "macOS 자동")
            case .rpm(let r): text = "\(Int(r)) rpm  " + String(repeating: "█", count: Int(r / fan.maxRPM * 30))
            }
            print(String(format: "%5.0f°C  ", t) + text)
        }

    case "use":
        guard let name = rest.first else { throw usageError("use <profile>", "use <프로필>") }
        try update { c in
            c.activeProfile = try requireProfile(c, name).name
            c.override = nil
        }
        print(L("Everyday profile → \(name)", "평소 프로필 → \(name)"))

    case "override", "toggle":
        guard let name = rest.first else { throw usageError("\(cmd) <profile> [--for 30m]", "\(cmd) <프로필> [--for 30m]") }
        if name == "off" || name == "none" {
            try update { $0.override = nil }
            print(L("Temporary switch ended", "일시 전환 해제"))
            return
        }
        let until = try forOption.map { Date().addingTimeInterval(try parseDuration($0)) }
        var turnedOn = true
        try update { c in
            let p = try requireProfile(c, name)
            if cmd == "toggle", let o = c.override, o.profile.caseInsensitiveCompare(p.name) == .orderedSame,
               o.until.map({ $0 > Date() }) ?? true {
                c.override = nil
                turnedOn = false
            } else {
                c.override = Override(profile: p.name, until: until)
            }
        }
        print(turnedOn ? L("Temporarily switched → ", "일시 전환 → ") + "\(name) (\(formatRemaining(until)))"
                       : L("Temporary switch ended", "일시 전환 해제"))

    case "fixed":
        guard rest.count == 2, let rpm = rest[1] == "max" ? Profile.maxRPMSentinel : Double(rest[1]) else {
            throw usageError("fixed <profile> <rpm|max>", "fixed <프로필> <rpm|max>")
        }
        try update { c in upsert(&c, Profile(name: rest[0], mode: .fixed, rpm: rpm)) }
        print("\(rest[0]): \(describe(Profile(name: rest[0], mode: .fixed, rpm: rpm)))")

    case "curve":
        guard rest.count >= 2 else { throw usageError("curve <profile> 50:30 60:50 80:100", "curve <프로필> 50:30 60:50 80:100") }
        let points = try rest.dropFirst().map { s -> CurvePoint in
            let parts = s.replacingOccurrences(of: "%", with: "").split(separator: ":")
            guard parts.count == 2, let t = Double(parts[0]), let p = Double(parts[1]) else {
                throw CLIError(L("Invalid point: \(s) (temp:percent, e.g. 60:50)", "점 형식 오류: \(s) (온도:퍼센트, 예 60:50)"))
            }
            return CurvePoint(temp: t, percent: p)
        }
        try update { c in upsert(&c, Profile(name: rest[0], mode: .curve, curve: points)) }
        print("\(rest[0]): \(describe(Profile(name: rest[0], mode: .curve, curve: points)))")

    case "auto":
        guard let name = rest.first else { throw usageError("auto <profile>", "auto <프로필>") }
        try update { c in upsert(&c, Profile(name: name, mode: .auto)) }
        print("\(name): " + L("macOS automatic", "macOS 자동"))

    case "hotkey":
        guard rest.count == 2 else { throw usageError("hotkey <profile> <ctrl+opt+cmd+m|none>", "hotkey <프로필> <ctrl+opt+cmd+m|none>") }
        let key: String?
        if rest[1] == "none" { key = nil } else {
            guard let h = Hotkey(rest[1]) else {
                throw CLIError(L("Invalid hotkey: \(rest[1]) — e.g. ctrl+opt+cmd+m, cmd+shift+f12 (a modifier is required, except for F-keys)",
                                 "단축키 형식 오류: \(rest[1]) — 예: ctrl+opt+cmd+m, cmd+shift+f12 (수정키 필수, F키 예외)"))
            }
            key = h.string
        }
        try update { c in
            guard let i = c.profiles.firstIndex(where: { $0.name.caseInsensitiveCompare(rest[0]) == .orderedSame }) else {
                throw ConfigError.unknownProfile(rest[0])
            }
            if let key, let other = c.profiles.first(where: { $0.hotkey.flatMap(Hotkey.init) == Hotkey(key) && $0.name != c.profiles[i].name }) {
                throw CLIError(L("That hotkey is already used by '\(other.name)'", "이미 '\(other.name)'에 지정된 단축키입니다"))
            }
            c.profiles[i].hotkey = key
        }
        let symbol = key.flatMap(Hotkey.init)?.symbol ?? L("none", "없음")
        print(L("\(rest[0]) hotkey: \(symbol) (works while the menu bar app is running)",
                "\(rest[0]) 단축키: \(symbol) (메뉴바 앱이 실행 중이어야 동작)"))

    case "remove":
        guard let name = rest.first else { throw usageError("remove <profile>", "remove <프로필>") }
        try update { c in
            let p = try requireProfile(c, name)
            guard p.name != c.activeProfile else {
                throw CLIError(L("The everyday profile can't be deleted. Switch with `use` first",
                                 "평소 프로필은 삭제할 수 없습니다. 먼저 use로 바꾸세요"))
            }
            c.profiles.removeAll { $0.name == p.name }
            if c.override?.profile == p.name { c.override = nil }
        }
        print(L("\(name) deleted", "\(name) 삭제"))

    case "emergency":
        guard let v = rest.first else { throw usageError("emergency <temp|off>", "emergency <온도|off>") }
        let temp: Double? = v == "off" ? nil : Double(v)
        if v != "off" && temp == nil { throw CLIError(L("Expected a number or off", "숫자 또는 off")) }
        try update { $0.emergencyTemp = temp }
        print(L("Emergency temperature: ", "비상 온도: ")
              + (temp.map { L("full speed at \(Int($0))°C and above", "\(Int($0))°C 이상이면 최대 속도") } ?? L("off", "끔")))

    case "language", "lang":
        guard let code = rest.first else {
            print(L("Language: ", "언어: ") + "\(L10n.language.rawValue) (\(L10n.language.displayName))")
            print(Language.allCases.map { "  \($0.rawValue)  \($0.displayName)" }.joined(separator: "\n"))
            return
        }
        guard let lang = Language(code: code) else {
            throw CLIError(L("Unsupported language: \(code) (en, ko)", "지원하지 않는 언어: \(code) (en, ko)"))
        }
        try update { $0.language = lang }
        L10n.set(lang)
        print(L("Language → English", "언어 → 한국어"))

    case "config":
        if rest.first == "show" {
            _ = try ConfigStore.load(configURL)
            print(try String(contentsOf: configURL, encoding: .utf8))
        } else {
            print(configURL.path)
        }

    case "daemon":
        guard getuid() == 0 || dryRunFlag else {
            throw CLIError(L("daemon requires root (sudo fanpilot daemon, or --dry-run)",
                             "daemon은 root 권한이 필요합니다 (sudo fanpilot daemon, 또는 --dry-run)"))
        }
        if !FileManager.default.fileExists(atPath: configURL.path) { try update { _ in } }
        let controller = try Controller(configURL: configURL, dryRun: dryRunFlag) { msg in
            let ts = ISO8601DateFormatter().string(from: Date())
            print("[\(ts)] \(msg)")
            fflush(stdout)
        }
        controller.run()

    case "install":
        guard let user = userOption ?? ProcessInfo.processInfo.environment["SUDO_USER"] else {
            throw usageError("install [--user <name>]  (sudo)", "install [--user <이름>]  (sudo)")
        }
        let others = conflictingFanApps()
        try Installer.install(source: Bundle.main.executablePath ?? CommandLine.arguments[0], user: user)
        print(L("Installed: \(Installer.binaryPath), daemon \(Installer.label) is running",
                "설치 완료: \(Installer.binaryPath), 데몬 \(Installer.label) 실행 중"))
        print(L("Log: ", "로그: ") + Installer.logPath)
        if !others.isEmpty {
            print("⚠️  " + L("Other fan control apps are running: ", "다른 팬 제어 프로그램이 실행 중입니다: ") + others.joined(separator: ", "))
            print(L("   They overwrite each other's fan speeds — turn off their fan control or quit them.",
                    "   서로 팬 속도를 덮어쓰므로 해당 앱의 팬 제어를 끄거나 종료하세요."))
        }

    case "uninstall":
        try Installer.uninstall()
        print(L("Removed the daemon and returned fans to macOS automatic control. (The config file is kept)",
                "데몬을 제거하고 팬을 macOS 자동 제어로 되돌렸습니다. (설정 파일은 남겨둡니다)"))

    case "reset":
        guard getuid() == 0 else { throw CLIError(L("reset requires root (sudo fanpilot reset)", "reset은 root 권한이 필요합니다 (sudo fanpilot reset)")) }
        try Fans(smc: try SMC()).restoreAuto()
        print(L("Fans returned to macOS automatic control. (If the daemon is running it takes over again on the next cycle)",
                "팬을 macOS 자동 제어로 되돌렸습니다. (데몬이 실행 중이면 다음 주기에 다시 제어합니다)"))

    default:
        throw CLIError(L("Unknown command: ", "알 수 없는 명령: ") + "\(cmd)\n\n\(usage)")
    }
}

func usageError(_ en: String, _ ko: String) -> CLIError {
    CLIError(L("Usage: fanpilot ", "사용법: fanpilot ") + L(en, ko))
}

/// 팬을 동시에 제어할 수 있는 알려진 프로그램
func conflictingFanApps() -> [String] {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/ps")
    p.arguments = ["-axo", "comm"]
    let pipe = Pipe()
    p.standardOutput = pipe
    guard (try? p.run()) != nil else { return [] }
    let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    p.waitUntilExit()
    let known = ["Macs Fan Control", "macsfancontrol.smcwrite", "fan-control", "TG Pro", "Stats"]
    return known.filter { name in out.split(separator: "\n").contains { $0.hasSuffix(name) } }
}

func upsert(_ c: inout Config, _ p: Profile) {
    if let i = c.profiles.firstIndex(where: { $0.name.caseInsensitiveCompare(p.name) == .orderedSame }) {
        var merged = p
        merged.name = c.profiles[i].name
        merged.hotkey = c.profiles[i].hotkey
        // 모드를 바꿔도 다른 모드의 값은 보존 (GUI에서 다시 전환할 때 유용)
        if p.mode != .curve { merged.curve = c.profiles[i].curve }
        if p.mode != .fixed { merged.rpm = c.profiles[i].rpm }
        c.profiles[i] = merged
    } else {
        c.profiles.append(p)
    }
}

do {
    try run()
} catch {
    FileHandle.standardError.write((L("Error: ", "오류: ") + "\(error)\n").data(using: .utf8)!)
    exit(1)
}
