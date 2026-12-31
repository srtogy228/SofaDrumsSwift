// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SofaDrumsSwift",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SofaDrumsSwift", targets: ["SofaDrumsSwift"])
    ],
    targets: [
        .executableTarget(
            name: "SofaDrumsSwift",
            path: "Sources/SofaDrumsSwift",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreMIDI"),
                .linkedFramework("CoreImage"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
