import AppKit
import FanPilotCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var config: Config = .default { didSet { L10n.use(config) } }
    @Published private(set) var status: Status?
    @Published private(set) var daemonRunning = false
    @Published private(set) var liveTemp: Double?
    @Published private(set) var liveFans: [FanInfo] = []
    @Published var lastError: String?
    @Published var failedHotkeys: [String] = []
    @Published var hotkeyMinutes = UserDefaults.standard.integer(forKey: "hotkeyMinutes") {
        didSet { UserDefaults.standard.set(hotkeyMinutes, forKey: "hotkeyMinutes") }
    }

    let configURL = ConfigStore.defaultURL()
    let label = BarLabel()
    private var configMTime: Int?
    private var statusMTime: Int?
    private var statusTime = Date.distantPast
    private var timer: Timer?
    private let hotkeys = HotkeyCenter()
    private lazy var smc = try? SMC()
    private lazy var sensor = smc.map(CPUTemperature.init)
    private lazy var fanReader = smc.map(Fans.init)

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 1
    }

    var cpuTemp: Double? { daemonRunning ? status?.cpuTemp : liveTemp }
    var fans: [FanInfo] { daemonRunning ? status?.fans ?? [] : liveFans }
    var liveOverride: Override? { config.liveOverride() }

    private func assign<T: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    func refresh() {
        let mtime = modificationTime(configURL.path)
        if mtime == nil || mtime != configMTime {
            do {
                config = try ConfigStore.load(configURL)
                configMTime = modificationTime(configURL.path)
                registerHotkeys()
            } catch {
                lastError = L("Config file error: ", "설정 파일 오류: ") + error.localizedDescription
            }
        }
        let smtime = modificationTime(StatusStore.url.path)
        if smtime != statusMTime, var s = StatusStore.load() {
            statusMTime = smtime
            statusTime = s.updatedAt
            s.updatedAt = .distantPast
            assign(\.status, s)
        }
        assign(\.daemonRunning, Date().timeIntervalSince(statusTime) < max(10, config.intervalSeconds * 5))
        if !daemonRunning {
            assign(\.liveTemp, sensor?.average().map { ($0 * 10).rounded() / 10 })
            assign(\.liveFans, fanReader?.all() ?? [])
        }
        let t = cpuTemp.map { "\(Int($0.rounded()))°" } ?? "--°"
        let o = liveOverride
        label.set(o.map { "\(t) · \($0.profile)" } ?? t, o != nil)
    }

    func use(_ name: String) {
        modify { c in
            c.activeProfile = name
            c.override = nil
        }
    }

    func toggleOverride(_ name: String) {
        let until = hotkeyMinutes > 0 ? Date().addingTimeInterval(Double(hotkeyMinutes) * 60) : nil
        modify { $0.toggleOverride(name, until: until) }
    }

    func clearOverride() { modify { $0.override = nil } }

    func save(_ newConfig: Config) -> [String] {
        let errors = newConfig.validate()
        guard errors.isEmpty else { return errors }
        do {
            try ConfigStore.save(newConfig, to: configURL)
            configMTime = nil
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

    func registerHotkeys() {
        let bindings: [(Hotkey, () -> Void)] = config.profiles.compactMap { p in
            p.hotkey.flatMap(Hotkey.init).map { hk in
                (hk, { [weak self] in
                    guard let self else { return }
                    toggleOverride(p.name)
                    NSSound(named: liveOverride != nil ? "Tink" : "Pop")?.play()
                })
            }
        }
        assign(\.failedHotkeys, hotkeys.register(bindings).map(\.symbol))
    }

    func suspendHotkeys() { hotkeys.unregisterAll() }

    func installDaemon() {
        let cli = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/fanpilot").path
        guard FileManager.default.isExecutableFile(atPath: cli) else {
            lastError = L("fanpilot is missing from the app bundle. Run ./scripts/install.sh in Terminal.",
                          "앱 번들에 fanpilot이 없습니다. 터미널에서 ./scripts/install.sh 를 실행하세요.")
            return
        }
        let cmd = "'\(cli)' install --user '\(NSUserName())'"
        let script = "do shell script \"\(cmd.replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if let err, (err[NSAppleScript.errorNumber] as? Int) != -128 {
            lastError = L("Daemon install failed: ", "데몬 설치 실패: ") + "\(err[NSAppleScript.errorMessage] ?? err)"
        }
        refresh()
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                try newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            } catch {
                lastError = L("Failed to update login item: ", "로그인 항목 설정 실패: ") + error.localizedDescription
            }
            objectWillChange.send()
        }
    }
}
