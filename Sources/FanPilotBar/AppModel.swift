import AppKit
import FanPilotCore
import ServiceManagement
import SwiftUI

/// 메뉴바 앱의 상태. 설정 파일과 데몬 상태 파일을 2초마다 확인한다.
/// GUI는 팬을 직접 제어하지 않고 설정 파일만 수정한다 — 실제 제어는 root 데몬이 한다.
@MainActor
final class AppModel: ObservableObject {
    /// 설정이 바뀌면 표시 언어도 함께 바꾼다 (SwiftUI는 config 변경으로 다시 그린다)
    @Published private(set) var config: Config = .default {
        didSet { L10n.use(config) }
    }
    @Published private(set) var status: Status?
    @Published private(set) var daemonRunning = false
    @Published private(set) var liveTemp: Double?
    @Published private(set) var liveFans: [FanInfo] = []
    @Published var lastError: String?
    @Published var failedHotkeys: [String] = []
    /// 단축키로 전환할 때 유지 시간(분). 0 = 다시 누를 때까지
    @Published var hotkeyMinutes: Int = UserDefaults.standard.integer(forKey: "hotkeyMinutes") {
        didSet { UserDefaults.standard.set(hotkeyMinutes, forKey: "hotkeyMinutes") }
    }

    let configURL = ConfigStore.defaultURL()
    private var configModified: Date?
    private var timer: Timer?
    private let hotkeys = HotkeyCenter()
    private lazy var smc: SMC? = try? SMC()
    private lazy var sensor: CPUTemperature? = smc.map { CPUTemperature(smc: $0) }
    private lazy var fanReader: Fans? = smc.map { Fans(smc: $0) }

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: 표시용 값

    var cpuTemp: Double? { daemonRunning ? status?.cpuTemp : liveTemp }
    var fans: [FanInfo] { daemonRunning ? (status?.fans ?? []) : liveFans }
    var effectiveProfile: Profile? { config.effectiveProfile() }

    var overrideActive: Bool {
        guard let o = config.override else { return false }
        return o.until.map { $0 > Date() } ?? true
    }

    var menuBarTitle: String {
        let t = cpuTemp.map { "\(Int($0.rounded()))°" } ?? "--°"
        return overrideActive ? "\(t) · \(config.override!.profile)" : t
    }

    // MARK: 갱신

    func refresh() {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: configURL.path))?[.modificationDate] as? Date
        if mtime == nil || mtime != configModified {
            do {
                config = try ConfigStore.load(configURL)
                configModified = mtime ?? Date()
                registerHotkeys()
            } catch {
                lastError = L("Config file error: ", "설정 파일 오류: ") + error.localizedDescription
            }
        }
        if let s = StatusStore.load(), StatusStore.isFresh(s, interval: config.intervalSeconds) {
            status = s
            daemonRunning = true
        } else {
            daemonRunning = false
            // 데몬이 없을 때만 직접 읽는다 (읽기는 일반 권한으로 가능)
            liveTemp = sensor?.average()
            liveFans = fanReader?.all() ?? []
        }
    }

    // MARK: 동작

    func use(_ name: String) {
        modify { c in
            c.activeProfile = name
            c.override = nil
        }
    }

    /// 같은 프로필로 이미 전환돼 있으면 해제, 아니면 전환
    func toggleOverride(_ name: String, minutes: Int? = nil) {
        let mins = minutes ?? hotkeyMinutes
        modify { c in
            if let o = c.override, o.profile == name, o.until.map({ $0 > Date() }) ?? true {
                c.override = nil
            } else {
                c.override = Override(profile: name, until: mins > 0 ? Date().addingTimeInterval(Double(mins) * 60) : nil)
            }
        }
    }

    func clearOverride() { modify { $0.override = nil } }

    func save(_ newConfig: Config) -> [String] {
        let errors = newConfig.validate()
        guard errors.isEmpty else { return errors }
        do {
            try ConfigStore.save(newConfig, to: configURL)
            config = newConfig
            configModified = nil
            refresh()
            return []
        } catch {
            return [error.localizedDescription]
        }
    }

    private func modify(_ change: (inout Config) -> Void) {
        var c = config
        change(&c)
        let errors = save(c)
        lastError = errors.isEmpty ? nil : errors.joined(separator: "\n")
    }

    // MARK: 단축키

    func registerHotkeys() {
        let bindings: [(Hotkey, () -> Void)] = config.profiles.compactMap { p in
            guard let hk = p.hotkey.flatMap(Hotkey.init) else { return nil }
            let name = p.name
            return (hk, { [weak self] in
                guard let self else { return }
                self.toggleOverride(name)
                NSSound(named: self.overrideActive ? "Tink" : "Pop")?.play()
            })
        }
        failedHotkeys = hotkeys.register(bindings).map(\.symbol)
    }

    func suspendHotkeys() { hotkeys.unregisterAll() }

    // MARK: 데몬 설치 (관리자 암호 요청)

    var bundledCLI: String? {
        let path = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/fanpilot").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    func installDaemon() {
        guard let cli = bundledCLI else {
            lastError = L("fanpilot is missing from the app bundle. Run ./scripts/install.sh in Terminal.",
                          "앱 번들에 fanpilot이 없습니다. 터미널에서 ./scripts/install.sh 를 실행하세요.")
            return
        }
        let cmd = "'\(cli)' install --user '\(NSUserName())'"
        let script = "do shell script \"\(cmd.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if let err, (err[NSAppleScript.errorNumber] as? Int) != -128 { // -128 = 사용자가 취소
            lastError = L("Daemon install failed: ", "데몬 설치 실패: ") + "\(err[NSAppleScript.errorMessage] ?? err)"
        }
        refresh()
    }

    // MARK: 로그인 시 실행

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                lastError = L("Failed to update login item: ", "로그인 항목 설정 실패: ") + error.localizedDescription
            }
            objectWillChange.send()
        }
    }
}
