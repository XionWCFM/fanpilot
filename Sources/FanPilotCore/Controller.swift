import Foundation

public enum FanCommand: Equatable { case auto, rpm(Double) }

public enum Decision {
    public static let releaseHysteresis = 3.0

    public static func command(profile: Profile, temp: Double?, fan: FanInfo,
                               emergencyTemp: Double?, currentlyManual: Bool) -> FanCommand {
        if let e = emergencyTemp, let t = temp, t >= e { return .rpm(fan.maxRPM) }
        switch profile.mode {
        case .auto: return .auto
        case .fixed: return .rpm(max(fan.minRPM, min(fan.maxRPM, profile.rpm)))
        case .curve:
            guard let t = temp else { return .auto }
            let pct = FanCurve.percent(at: t, profile.curve)
            if pct > 0 { return .rpm(FanCurve.rpm(percent: pct, minRPM: fan.minRPM, maxRPM: fan.maxRPM)) }
            return currentlyManual && FanCurve.percent(at: t + releaseHysteresis, profile.curve) > 0 ? .rpm(fan.minRPM) : .auto
        }
    }
}

public final class Controller {
    private let configURL: URL
    private let fans: Fans
    private let sensor: CPUTemperature
    private let dryRun: Bool
    private let log: (String) -> Void
    private var config = Config.default
    private var configMTime: Int?
    private var configError: String?
    private var temp: Double?
    private var applied: [FanCommand?]
    private var lastStatus: Status?
    private var lastProfile: String?
    private var timer: DispatchSourceTimer?
    private var signalSources: [DispatchSourceSignal] = []

    public init(configURL: URL, dryRun: Bool = false, log: @escaping (String) -> Void = { print($0) }) throws {
        let smc = try SMC()
        self.configURL = configURL
        self.dryRun = dryRun
        self.log = log
        fans = Fans(smc: smc)
        sensor = CPUTemperature(smc: smc)
        applied = Array(repeating: nil, count: fans.count)
        reloadConfig()
    }

    public func run() -> Never {
        log(L("FanPilot daemon started — \(fans.count) fan(s), \(sensor.keys.count) CPU sensor(s), config \(configURL.path)",
              "FanPilot 데몬 시작 — 팬 \(fans.count)개, CPU 센서 \(sensor.keys.count)개, 설정 \(configURL.path)"))
        signalSources = [SIGTERM, SIGINT, SIGHUP].map { sig in
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in self?.shutdown(); exit(0) }
            src.resume()
            return src
        }
        schedule()
        dispatchMain()
    }

    public func shutdown() {
        if dryRun { return log(L("Stopped (dry-run)", "종료 (dry-run)")) }
        log(L("Stopping: returning fans to macOS automatic control", "종료: 팬을 시스템 자동 제어로 되돌립니다"))
        do { try fans.restoreAuto() } catch { log(L("Failed to restore automatic control: \(error)", "자동 복구 실패: \(error)")) }
        try? FileManager.default.removeItem(at: StatusStore.url)
    }

    private func schedule() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: config.intervalSeconds, leeway: .milliseconds(500))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    public func tick() {
        let interval = config.intervalSeconds
        reloadConfig()
        temp = sensor.average().map { raw in temp.map { ($0 + raw) / 2 } ?? raw }
        let now = Date()
        let profile = config.effectiveProfile(now: now) ?? Profile(name: "auto", mode: .auto)
        let emergency = config.emergencyTemp.map { e in temp.map { $0 >= e } ?? false } ?? false
        var infos = fans.all()
        var problem = configError

        if !dryRun, let last = lastStatus, last.profile != profile.name {
            writeStatus(status(now, profile, infos, emergency, problem))
        }

        var restore = false
        for (id, fan) in infos.enumerated() {
            let cmd = Decision.command(profile: profile, temp: temp, fan: fan, emergencyTemp: config.emergencyTemp,
                                       currentlyManual: applied[id].map { $0 != .auto } ?? false)
            guard case .rpm(let target) = cmd else {
                if applied[id] != .auto { restore = true }
                applied[id] = .auto
                continue
            }
            var previous: Double?
            if case .rpm(let p) = applied[id] { previous = p }
            let drifted = !dryRun && (!fan.manual || previous.map { abs(fan.targetRPM - $0) > 25 } ?? true)
            if !drifted, let p = previous, abs(p - target) < 50 { continue }
            if dryRun {
                log("[dry-run] " + L("fan", "팬") + "\(id) → \(Int(target)) rpm (\(profile.name), \(tempText))")
            } else {
                do { try fans.setRPM(id, target, manual: fan.manual) } catch {
                    problem = L("Fan control failed: \(error)", "팬 제어 실패: \(error)")
                    log(problem!)
                    continue
                }
                infos[id].targetRPM = target
                infos[id].manual = true
                if previous == nil || lastProfile != profile.name { log(L("fan", "팬") + "\(id) → \(Int(target)) rpm (\(profile.name))") }
            }
            applied[id] = cmd
        }

        if restore {
            let message = L("fans → macOS automatic", "팬 → macOS 자동")
            if dryRun {
                log("[dry-run] \(message) (\(profile.name), \(tempText))")
            } else {
                do {
                    try fans.restoreAuto()
                    log("\(message) (\(profile.name))")
                    for i in infos.indices where applied[i] == .auto { infos[i].manual = false }
                } catch {
                    problem = L("Failed to restore automatic control: \(error)", "자동 복구 실패: \(error)")
                    log(problem!)
                }
            }
        }

        if !dryRun { writeStatus(status(now, profile, infos, emergency, problem)) }
        lastProfile = profile.name
        if config.intervalSeconds != interval { schedule() }
    }

    private var tempText: String { temp.map { String(format: "%.1f°C", $0) } ?? "-" }

    private func status(_ now: Date, _ profile: Profile, _ fans: [FanInfo], _ emergency: Bool, _ error: String?) -> Status {
        let o = config.liveOverride(now)
        let overridden = o.map { profile.name.caseInsensitiveCompare($0.profile) == .orderedSame } ?? false
        return Status(updatedAt: now, cpuTemp: temp.map { ($0 * 10).rounded() / 10 }, profile: profile.name,
                      mode: profile.mode, overridden: overridden, overrideUntil: overridden ? o?.until : nil,
                      fans: fans, emergency: emergency, error: error)
    }

    private func writeStatus(_ s: Status) {
        if let last = lastStatus, s.updatedAt.timeIntervalSince(last.updatedAt) < 10, Self.coarse(s) == Self.coarse(last) { return }
        StatusStore.save(s)
        lastStatus = s
    }

    private static func coarse(_ s: Status) -> Status {
        var c = s
        c.updatedAt = .distantPast
        for i in c.fans.indices { c.fans[i].rpm = (c.fans[i].rpm / 50).rounded() * 50 }
        return c
    }

    private func reloadConfig() {
        let mtime = modificationTime(configURL.path)
        guard mtime != configMTime else { return }
        configMTime = mtime
        do {
            let c = try ConfigStore.read(configURL)
            let errors = c.validate()
            guard errors.isEmpty else {
                configError = ConfigError.invalid(errors).description
                return log(configError! + L(" — keeping previous config", " — 이전 설정 유지"))
            }
            L10n.use(c)
            if c != config { log(L("Config applied: ", "설정 적용: ") + (c.effectiveProfile()?.name ?? "-")) }
            config = c
            configError = nil
        } catch {
            configError = L("Cannot read config: \(error.localizedDescription) — keeping previous config",
                            "설정을 읽을 수 없음: \(error.localizedDescription) — 이전 설정 유지")
            log(configError!)
        }
    }
}
