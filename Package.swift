// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ApoloCore",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "ApoloCore", path: "Sources/Apolo", exclude: ["ApoloApp.swift"]),
        .testTarget(name: "ApoloTests", dependencies: ["ApoloCore"], path: "Tests/ApoloTests")
    ]
)
