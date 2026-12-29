// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NexLink",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "NexLinkCore", targets: ["NexLinkCore"]),
        .library(name: "NexLinkFeatures", targets: ["NexLinkFeatures"]),
        .executable(name: "NexLinkApp", targets: ["NexLinkApp"]),
        .executable(name: "nexlink", targets: ["NexLinkCLI"])
    ],
    targets: [
        .target(
            name: "NexLinkCore",
            path: "NexLink/Core",
            linkerSettings: [
                .linkedFramework("Network"),
                .linkedFramework("Security"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("VideoToolbox")
            ]
        ),
        .target(
            name: "NexLinkFeatures",
            dependencies: ["NexLinkCore"],
            path: "NexLink/Features"
        ),
        .executableTarget(
            name: "NexLinkApp",
            dependencies: ["NexLinkCore", "NexLinkFeatures"],
            path: "NexLink/App"
        ),
        .executableTarget(
            name: "NexLinkCLI",
            dependencies: ["NexLinkCore"],
            path: "CLI"
        ),
        .testTarget(
            name: "NexLinkCoreTests",
            dependencies: ["NexLinkCore"],
            path: "Tests/NexLinkCoreTests"
        ),
        .testTarget(
            name: "NexLinkCLITests",
            dependencies: ["NexLinkCLI", "NexLinkCore"],
            path: "Tests/NexLinkCLITests"
        )
    ],
    swiftLanguageModes: [.v6]
)
