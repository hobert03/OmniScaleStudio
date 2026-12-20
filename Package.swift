// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OmniScaleStudio",
    defaultLocalization: "zh-Hant",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OmniScaleCore",
            targets: ["OmniScaleCore"]
        ),
        .executable(
            name: "OmniScaleStudio",
            targets: ["OmniScaleApp"]
        ),
        .executable(
            name: "omniscale-cli",
            targets: ["OmniScaleCLI"]
        )
    ],
    targets: [
        .target(
            name: "OmniScaleCore",
            dependencies: [],
            path: "Sources/OmniScaleCore",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("AVFoundation")
            ]
        ),
        .executableTarget(
            name: "OmniScaleApp",
            dependencies: ["OmniScaleCore"],
            path: "Sources/OmniScaleApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "OmniScaleCLI",
            dependencies: ["OmniScaleCore"],
            path: "Sources/OmniScaleCLI"
        ),
        .testTarget(
            name: "OmniScaleCoreTests",
            dependencies: ["OmniScaleCore"],
            path: "Tests/OmniScaleCoreTests"
        )
    ]
)
