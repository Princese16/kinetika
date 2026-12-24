// swift-tools-version: 6.2
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Kinetika",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: []),
    ],
    targets: [
        .target(name: "KinetikaCore", swiftSettings: v5),
        .target(
            name: "KinetikaKit",
            dependencies: ["KinetikaCore", .product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: v5
        ),
        .executableTarget(name: "Kinetika", dependencies: ["KinetikaCore", "KinetikaKit"], swiftSettings: v5),
        .executableTarget(name: "KinetikaFixture", swiftSettings: v5),
        .testTarget(name: "KinetikaCoreTests", dependencies: ["KinetikaCore", "KinetikaKit"], swiftSettings: v5),
    ]
)
