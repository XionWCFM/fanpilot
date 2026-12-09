// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FanPilot",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "fanpilot", targets: ["fanpilot"]),
        .executable(name: "FanPilotBar", targets: ["FanPilotBar"]),
    ],
    targets: [
        // 하드웨어(SMC), 설정, 팬 커브 계산, 제어 루프. CLI/GUI가 공유한다.
        .target(name: "FanPilotCore", linkerSettings: [.linkedFramework("IOKit")]),
        // CLI + 백그라운드 데몬 (root LaunchDaemon으로 실행)
        .executableTarget(name: "fanpilot", dependencies: ["FanPilotCore"]),
        // 메뉴바 GUI + 전역 단축키
        .executableTarget(
            name: "FanPilotBar",
            dependencies: ["FanPilotCore"],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(name: "FanPilotCoreTests", dependencies: ["FanPilotCore"]),
    ]
)
