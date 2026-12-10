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
        .target(name: "FanPilotCore", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "fanpilot", dependencies: ["FanPilotCore"]),
        .executableTarget(
            name: "FanPilotBar",
            dependencies: ["FanPilotCore"],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(name: "FanPilotCoreTests", dependencies: ["FanPilotCore"]),
    ]
)
