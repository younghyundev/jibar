// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JiraApp",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "JiraCore"),
        .executableTarget(name: "JiraApp", dependencies: ["JiraCore"]),
        .testTarget(name: "JiraCoreTests", dependencies: ["JiraCore"]),
    ]
)
