// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Assistia",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "Assistia", path: "Assistia/Core"),
        .testTarget(name: "AssistiaTests", dependencies: ["Assistia"], path: "AssistiaTests")
    ]
)
