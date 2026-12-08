// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "agent-chrome",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "agent-chrome", swiftSettings: [.swiftLanguageMode(.v5)], linkerSettings: [.linkedFramework("CoreGraphics")]),
    ]
)
