// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HotMic",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "HotMic", targets: ["HotMic"])],
    targets: [
        .executableTarget(
            name: "HotMic",
            swiftSettings: [.unsafeFlags(["-parse-as-library"])]
        )
    ]
)
