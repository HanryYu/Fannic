// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Fanline",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Fanline", targets: ["Fanline"]),
        .executable(name: "FanlineHelper", targets: ["FanlineHelper"]),
        .library(name: "FanlineCore", targets: ["FanlineCore"])
    ],
    targets: [
        .target(name: "FanlineCore", resources: [.process("Resources")]),
        .target(name: "CSMC", publicHeadersPath: "include",
                linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .target(name: "FanlineHardware", dependencies: ["FanlineCore", "CSMC"],
                linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Security")]),
        .executableTarget(name: "FanlineHelper", dependencies: ["FanlineCore", "FanlineHardware", "CSMC"]),
        .executableTarget(name: "Fanline", dependencies: ["FanlineCore", "FanlineHardware"]),
        .testTarget(name: "FanlineCoreTests", dependencies: ["FanlineCore"]),
        .testTarget(name: "FanlineAppTests", dependencies: ["Fanline", "FanlineCore", "FanlineHardware"]),
        .testTarget(name: "FanlineHardwareTests", dependencies: ["FanlineHardware", "FanlineHelper", "FanlineCore"])
    ]
)
