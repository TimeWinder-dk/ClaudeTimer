// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeTimerMac",
    defaultLocalization: "da",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ClaudeTimer", targets: ["ClaudeTimerMac"])
    ],
    targets: [
        .target(name: "ClaudeTimerCore"),
        .executableTarget(
            name: "ClaudeTimerMac",
            dependencies: ["ClaudeTimerCore"]
        ),
        .executableTarget(
            name: "ClaudeTimerCheck",
            dependencies: ["ClaudeTimerCore"]
        ),
        .testTarget(
            name: "ClaudeTimerCoreTests",
            dependencies: ["ClaudeTimerCore"]
        )
    ]
)
