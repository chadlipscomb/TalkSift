// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "TalkSift",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ClipKit", targets: ["ClipKit"]),
        .executable(name: "TalkSift", targets: ["TalkSift"]),
        .executable(name: "talksift-cli", targets: ["talksift-cli"]),
    ],
    dependencies: [
        // ASR + diarization only: the TTS and text-normalization traits are left off.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.5", traits: ["Diarizer"]),
    ],
    targets: [
        .target(
            name: "ClipKit",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "TalkSift",
            dependencies: ["ClipKit"],
            path: "App",
            exclude: ["Info.plist"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "talksift-cli",
            dependencies: ["ClipKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClipKitTests",
            dependencies: ["ClipKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
