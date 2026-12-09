import Foundation

/// 팬 하나에 내릴 명령
public enum FanCommand: Equatable {
    /// macOS 기본 제어
    case auto
    /// 목표 RPM 고정
    case rpm(Double)
}

/// 순수 함수로 분리한 결정 로직 (테스트 대상).
public enum Decision {
    /// 커브가 0%로 떨어져 시스템 제어로 돌려줄 때, 경계에서 켜졌다 꺼졌다 하지 않도록 두는 온도 여유(°C)
    public static let releaseHysteresis = 3.0

    public static func command(profile: Profile, temp: Double?, fan: FanInfo,
                               emergencyTemp: Double?, currentlyManual: Bool) -> FanCommand {
        if let e = emergencyTemp, let t = temp, t >= e { return .rpm(fan.maxRPM) }
        switch profile.mode {
        case .auto:
            return .auto
        case .fixed:
            return .rpm(max(fan.minRPM, min(fan.maxRPM, profile.rpm)))
        case .curve:
            // 온도를 못 읽으면 안전하게 시스템에 맡긴다
            guard let t = temp else { return .auto }
            let pct = FanCurve.percent(at: t, profile.curve)
            if pct <= 0 {
                // 수동 제어 중이면 몇 도 더 내려가야 놓아준다
                if currentlyManual, FanCurve.percent(at: t + releaseHysteresis, profile.curve) > 0 {
                    return .rpm(fan.minRPM)
                }
                return .auto
            }
            return .rpm(FanCurve.rpm(percent: pct, minRPM: fan.minRPM, maxRPM: fan.maxRPM))
        }
    }
}

/// 백그라운드 제어 루프. root 권한으로 실행되어야 한다.
public final class Controller {
    private let configURL: URL
    private let smc: SMC
    private let fans: Fans
    private let sensor: CPUTemperature
    private var config: Config = .default
    private var configModified: Date?
    private var configError: String?
    private var smoothedTemp: Double?
    private var applied: [Int: FanCommand] = [:]
    private var lastStatus: Status?
    private var lastLoggedProfile: String?
    private var timer: DispatchSourceTimer?
    private var signalSources: [DispatchSourceSignal] = []
    private let log: (String) -> Void
    /// true면 SMC에 쓰지 않고 결정만 로그로 남긴다 (root 불필요)
    private let dryRun: Bool

    public init(configURL: URL, dryRun: Bool = false, log: @escaping (String) -> Void = { print($0) }) throws {
        self.configURL = configURL
        self.dryRun = dryRun
        self.log = log
        smc = try SMC()
        fans = Fans(smc: smc)
        sensor = CPUTemperature(smc: smc)
        reloadConfigIfNeeded()
    }

    /// 블로킹 실행. SIGTERM/SIGINT를 받으면 팬을 시스템 제어로 되돌리고 종료한다.
    public func run() -> Never {
        log(L("FanPilot daemon started — \(fans.count) fan(s), \(sensor.keys.count) CPU sensor(s), config \(configURL.path)",
              "FanPilot 데몬 시작 — 팬 \(fans.count)개, CPU 센서 \(sensor.keys.count)개, 설정 \(configURL.path)"))
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in self?.shutdown(); exit(0) }
            src.resume()
            signalSources.append(src)
        }
        schedule()
        dispatchMain()
    }

    public func shutdown() {
        if dryRun { log(L("Stopped (dry-run)", "종료 (dry-run)")); return }
        log(L("Stopping: returning fans to macOS automatic control", "종료: 팬을 시스템 자동 제어로 되돌립니다"))
        do { try fans.restoreAuto() } catch { log(L("Failed to restore automatic control: \(error)", "자동 복구 실패: \(error)")) }
        try? FileManager.default.removeItem(at: StatusStore.url)
    }

    private func schedule() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: config.intervalSeconds, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    /// 한 주기: 설정 확인 → 온도 측정 → 팬별 명령 결정 → 변화가 있을 때만 SMC 기록 → 상태 기록
    public func tick() {
        let oldInterval = config.intervalSeconds
        reloadConfigIfNeeded()

        if let raw = sensor.average() {
            // 지수 이동 평균으로 순간적인 튐을 완화
            smoothedTemp = smoothedTemp.map { $0 * 0.5 + raw * 0.5 } ?? raw
        } else {
            smoothedTemp = nil
        }

        let now = Date()
        let profile = config.effectiveProfile(now: now) ?? Profile(name: "auto", mode: .auto)
        var errorText = configError
        let emergency = config.emergencyTemp.map { e in smoothedTemp.map { $0 >= e } ?? false } ?? false

        // 수동 모드 진입은 M1~M4에서 몇 초 걸린다(Ftst 대기). 그동안 GUI/CLI가 이전 프로필을
        // 보여주지 않도록, 프로필이 바뀌었으면 팬을 건드리기 전에 상태부터 기록한다.
        if !dryRun, let last = lastStatus, last.profile != profile.name {
            writeStatusIfChanged(makeStatus(now: now, profile: profile, emergency: emergency, error: errorText))
        }

        var needsRestore = false
        for id in 0..<fans.count {
            let fan = fans.info(id)
            let cmd = Decision.command(profile: profile, temp: smoothedTemp, fan: fan,
                                       emergencyTemp: config.emergencyTemp,
                                       currentlyManual: applied[id].map { $0 != .auto } ?? false)
            switch cmd {
            case .auto:
                // 직전에 우리가 수동 제어했거나 첫 주기일 때만 되돌린다 (다른 앱과 싸우지 않도록)
                if applied[id] != .auto { needsRestore = true }
            case .rpm(let target):
                var previous: Double?
                if case .rpm(let p) = applied[id] { previous = p }
                // 하드웨어 상태가 우리가 설정한 값에서 벗어났는지 (잠자기 복귀 후 SMC 초기화, 다른 앱 개입 등)
                let drifted = dryRun ? false : !fan.manual || previous.map { abs(fan.targetRPM - $0) > 25 } ?? true
                // 50rpm 미만의 미세한 변화는 무시해 SMC 쓰기를 줄인다
                if !drifted, let p = previous, abs(p - target) < 50 { continue }
                if dryRun {
                    log("[dry-run] " + L("fan", "팬") + "\(id) → \(Int(target)) rpm (\(profile.name), \(tempText))")
                    applied[id] = cmd
                    continue
                }
                do {
                    try fans.setRPM(id, target)
                    if previous == nil || lastLoggedProfile != profile.name {
                        log(L("fan", "팬") + "\(id) → \(Int(target)) rpm (\(profile.name))")
                    }
                } catch {
                    errorText = L("Fan control failed: \(error)", "팬 제어 실패: \(error)")
                    log(errorText!)
                    continue
                }
            }
            applied[id] = cmd
        }
        if needsRestore && dryRun {
            log("[dry-run] " + L("fans → macOS automatic", "팬 → macOS 자동") + " (\(profile.name), \(tempText))")
        } else if needsRestore {
            do { try fans.restoreAuto(); log(L("fans → macOS automatic", "팬 → macOS 자동") + " (\(profile.name))") } catch {
                errorText = L("Failed to restore automatic control: \(error)", "자동 복구 실패: \(error)")
                log(errorText!)
            }
        }

        if !dryRun { writeStatusIfChanged(makeStatus(now: now, profile: profile, emergency: emergency, error: errorText)) }
        lastLoggedProfile = profile.name

        if config.intervalSeconds != oldInterval { schedule() }
    }

    private var tempText: String { smoothedTemp.map { String(format: "%.1f°C", $0) } ?? "-" }

    private func makeStatus(now: Date, profile: Profile, emergency: Bool, error: String?) -> Status {
        let overridden = config.override.map { o in
            (o.until.map { $0 > now } ?? true) && profile.name.caseInsensitiveCompare(o.profile) == .orderedSame
        } ?? false
        return Status(updatedAt: now, cpuTemp: smoothedTemp.map { ($0 * 10).rounded() / 10 },
                      profile: profile.name, mode: profile.mode, overridden: overridden,
                      overrideUntil: overridden ? config.override?.until : nil,
                      fans: fans.all(), emergency: emergency, error: error)
    }

    private func writeStatusIfChanged(_ s: Status) {
        // 디스크 쓰기를 줄이기 위해 의미 있는 변화나 10초 경과 시에만 기록
        if let last = lastStatus, s.updatedAt.timeIntervalSince(last.updatedAt) < 10 {
            var a = s, b = last
            a.updatedAt = b.updatedAt
            a.fans = a.fans.map { var f = $0; f.rpm = (f.rpm / 50).rounded() * 50; return f }
            b.fans = b.fans.map { var f = $0; f.rpm = (f.rpm / 50).rounded() * 50; return f }
            if a == b { return }
        }
        StatusStore.save(s)
        lastStatus = s
    }

    private func reloadConfigIfNeeded() {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: configURL.path))?[.modificationDate] as? Date
        guard mtime != configModified else { return }
        configModified = mtime
        do {
            let data = try Data(contentsOf: configURL)
            let c = try JSONDecoder.fanpilot.decode(Config.self, from: data)
            let errors = c.validate()
            if errors.isEmpty {
                L10n.use(c) // 로그 언어도 설정을 따른다
                if c != config { log(L("Config applied: ", "설정 적용: ") + (c.effectiveProfile()?.name ?? "-")) }
                config = c
                configError = nil
            } else {
                configError = ConfigError.invalid(errors).description
                log(configError! + L(" — keeping previous config", " — 이전 설정 유지"))
            }
        } catch {
            configError = L("Cannot read config: \(error.localizedDescription) — keeping previous config",
                            "설정을 읽을 수 없음: \(error.localizedDescription) — 이전 설정 유지")
            log(configError!)
        }
    }
}
