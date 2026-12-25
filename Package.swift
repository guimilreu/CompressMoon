// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CompressMoon",
    platforms: [.macOS(.v15)],
    targets: [
        // Measuring a picture is slow enough to need the last bit of speed, also while testing.
        .target(name: "MoonCore", swiftSettings: [.unsafeFlags(["-Ounchecked"])]),
        .executableTarget(name: "moon", dependencies: ["MoonCore"]),
        .executableTarget(name: "CompressMoon", dependencies: ["MoonCore"], swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "MoonCoreTests", dependencies: ["MoonCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "CompressMoonTests", dependencies: ["CompressMoon"], swiftSettings: [.defaultIsolation(MainActor.self)])
    ]
)
