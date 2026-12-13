// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "EveryMac",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "EveryMacCore", targets: ["EveryMacCore"]),
        .executable(name: "EveryMac", targets: ["EveryMac"])
    ],
    targets: [
        .target(
            name: "EveryMacCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("CoreServices")
            ]
        ),
        .executableTarget(
            name: "EveryMac",
            dependencies: ["EveryMacCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "EveryMacCoreTests",
            dependencies: ["EveryMacCore"]
        )
    ]
)
