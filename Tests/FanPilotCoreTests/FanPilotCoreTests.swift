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
        XCTAssertEqual(c.validate(), [])
    }

    func testValidation() {
        var c = Config.default
        c.activeProfile = "nope"
        c.profiles.append(Profile(name: "bad", mode: .fixed, rpm: 0, hotkey: "x"))
        XCTAssertEqual(c.validate().count, 3)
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
