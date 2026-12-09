@testable import FanPilotCore
import XCTest

final class CurveTests: XCTestCase {
    let pts = [CurvePoint(temp: 60, percent: 50), CurvePoint(temp: 50, percent: 30), CurvePoint(temp: 80, percent: 100)]

    func testInterpolation() {
        XCTAssertEqual(FanCurve.percent(at: 40, pts), 30) // 아래쪽은 첫 점 유지
        XCTAssertEqual(FanCurve.percent(at: 50, pts), 30)
        XCTAssertEqual(FanCurve.percent(at: 55, pts), 40)
        XCTAssertEqual(FanCurve.percent(at: 70, pts), 75)
        XCTAssertEqual(FanCurve.percent(at: 95, pts), 100) // 위쪽은 마지막 점 유지
        XCTAssertEqual(FanCurve.percent(at: 50, []), 0)
    }

    func testRPMClamp() {
        XCTAssertEqual(FanCurve.rpm(percent: 50, minRPM: 2000, maxRPM: 6000), 3000)
        XCTAssertEqual(FanCurve.rpm(percent: 10, minRPM: 2000, maxRPM: 6000), 2000)
        XCTAssertEqual(FanCurve.rpm(percent: 150, minRPM: 2000, maxRPM: 6000), 6000)
    }
}

final class DecisionTests: XCTestCase {
    let fan = FanInfo(id: 0, rpm: 0, minRPM: 2317, maxRPM: 6550, targetRPM: 0, manual: false)
    let curve = Profile(name: "c", mode: .curve, curve: [CurvePoint(temp: 50, percent: 0), CurvePoint(temp: 70, percent: 100)])

    func cmd(_ p: Profile, _ t: Double?, manual: Bool = false, emergency: Double? = nil) -> FanCommand {
        Decision.command(profile: p, temp: t, fan: fan, emergencyTemp: emergency, currentlyManual: manual)
    }

    func testFixedIgnoresTemperatureAndClamps() {
        XCTAssertEqual(cmd(Profile(name: "m", mode: .fixed, rpm: 3000), 99), .rpm(3000))
        XCTAssertEqual(cmd(Profile(name: "m", mode: .fixed, rpm: 1000), 40), .rpm(2317))
        XCTAssertEqual(cmd(Profile(name: "m", mode: .fixed, rpm: Profile.maxRPMSentinel), 40), .rpm(6550))
    }

    func testCurve() {
        XCTAssertEqual(cmd(curve, 40), .auto)
        XCTAssertEqual(cmd(curve, 70), .rpm(6550))
        XCTAssertEqual(cmd(curve, 60), .rpm(3275))
        XCTAssertEqual(cmd(curve, nil), .auto) // 센서 실패 → 시스템에 맡김
    }

    func testReleaseHysteresis() {
        // 수동 제어 중이면 49°C에서는 아직 놓지 않고, 47°C 이하에서 놓는다
        XCTAssertEqual(cmd(curve, 49, manual: true), .rpm(2317))
        XCTAssertEqual(cmd(curve, 47, manual: true), .auto)
        XCTAssertEqual(cmd(curve, 49, manual: false), .auto)
    }

    func testEmergencyOverridesEverything() {
        XCTAssertEqual(cmd(Profile(name: "m", mode: .fixed, rpm: 3000), 96, emergency: 95), .rpm(6550))
        XCTAssertEqual(cmd(Profile(name: "a", mode: .auto), 96, emergency: 95), .rpm(6550))
        XCTAssertEqual(cmd(Profile(name: "m", mode: .fixed, rpm: 3000), 94, emergency: 95), .rpm(3000))
    }
}

final class ConfigTests: XCTestCase {
    func testEffectiveProfile() {
        var c = Config.default
        XCTAssertEqual(c.effectiveProfile()?.name, "default")
        c.override = Override(profile: "meeting")
        XCTAssertEqual(c.effectiveProfile()?.name, "meeting")
        c.override = Override(profile: "meeting", until: Date().addingTimeInterval(-1))
        XCTAssertEqual(c.effectiveProfile()?.name, "default") // 만료되면 평소 프로필
    }

    func testDefaultIsValidAndRoundTrips() throws {
        XCTAssertEqual(Config.default.validate(), [])
        let data = try JSONEncoder.fanpilot.encode(Config.default)
        XCTAssertEqual(try JSONDecoder.fanpilot.decode(Config.self, from: data), Config.default)
    }

    func testHandWrittenConfig() throws {
        let json = """
        {"activeProfile":"quiet","profiles":[
          {"name":"quiet","mode":"curve","curve":[{"temp":50,"percent":20}]},
          {"name":"meeting","mode":"fixed","rpm":3000,"hotkey":"cmd+shift+m"}]}
        """
        let c = try JSONDecoder.fanpilot.decode(Config.self, from: Data(json.utf8))
        XCTAssertEqual(c.intervalSeconds, 2)
        XCTAssertNil(c.emergencyTemp)
        XCTAssertEqual(c.language, .en) // language가 없으면 영어
        XCTAssertEqual(c.validate(), [])
    }

    func testLanguageField() throws {
        func decode(_ lang: String) throws -> Language {
            let json = #"{"activeProfile":"a","language":"\#(lang)","profiles":[{"name":"a","mode":"auto"}]}"#
            return try JSONDecoder.fanpilot.decode(Config.self, from: Data(json.utf8)).language
        }
        XCTAssertEqual(try decode("ko"), .ko)
        XCTAssertEqual(try decode("ko_KR"), .ko)
        XCTAssertEqual(try decode("EN"), .en)
        XCTAssertEqual(try decode("fr"), .en) // 모르는 언어도 설정을 깨뜨리지 않는다
    }

    func testValidation() {
        var c = Config.default
        c.activeProfile = "nope"
        c.profiles.append(Profile(name: "bad", mode: .fixed, rpm: 0, hotkey: "x"))
        XCTAssertEqual(c.validate().count, 3)
    }
}

final class L10nTests: XCTestCase {
    override func tearDown() { L10n.set(.en) }

    func testDefaultIsEnglishAndSwitches() {
        L10n.use(nil)
        XCTAssertEqual(L("Fan", "팬"), "Fan")
        var c = Config.default
        c.language = .ko
        L10n.use(c)
        XCTAssertEqual(L("Fan", "팬"), "팬")
        XCTAssertTrue(Config.default.validate().isEmpty)
        XCTAssertTrue(ConfigError.unknownProfile("x").description.contains("프로필"))
    }

    func testRemaining() {
        let now = Date()
        L10n.set(.en)
        XCTAssertEqual(formatRemaining(nil, now: now), "until turned off")
        XCTAssertEqual(formatRemaining(now.addingTimeInterval(15), now: now), "15s left")
        XCTAssertEqual(formatRemaining(now.addingTimeInterval(30 * 60), now: now), "30m left")
        XCTAssertEqual(formatRemaining(now.addingTimeInterval(90 * 60), now: now), "1h 30m left")
        XCTAssertEqual(formatRemaining(now.addingTimeInterval(-5), now: now), "expired")
        L10n.set(.ko)
        XCTAssertEqual(formatRemaining(now.addingTimeInterval(15), now: now), "15초 남음")
        XCTAssertEqual(formatRemaining(now.addingTimeInterval(60 * 60), now: now), "1시간 남음")
    }
}

final class HotkeyTests: XCTestCase {
    func testParse() {
        let h = Hotkey("Ctrl+Option+Cmd+M")
        XCTAssertEqual(h?.keyCode, 46)
        XCTAssertEqual(h?.modifiers, Hotkey.ctrl | Hotkey.opt | Hotkey.cmd)
        XCTAssertEqual(h?.string, "ctrl+opt+cmd+m")
        XCTAssertEqual(h?.symbol, "⌃⌥⌘M")
        XCTAssertNotNil(Hotkey("f13"))
        XCTAssertNil(Hotkey("m"))          // 수정키 없는 일반 키는 거부
        XCTAssertNil(Hotkey("hyper+m"))
        XCTAssertEqual(Hotkey(keyCode: 46, modifiers: Hotkey.cmd | Hotkey.shift)?.string, "shift+cmd+m")
    }
}
