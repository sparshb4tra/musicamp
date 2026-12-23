// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Musicamp",
    platforms: [.macOS("14.4")],
    targets: [
        .executableTarget(
            name: "Musicamp",
            path: "Sources/Musicamp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Carbon"),
            ]
        ),
    ]
)
