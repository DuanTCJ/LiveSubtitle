// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LiveSubtitleApp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LiveSubtitleApp", targets: ["LiveSubtitleApp"])
    ],
    targets: [
        .executableTarget(
            name: "LiveSubtitleApp",
            path: "Sources/LiveSubtitleApp",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
            ]
        )
    ]
)
