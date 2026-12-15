// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "ImporterCore", platforms: [.macOS(.v14),.iOS(.v17)], targets: [
    .target(name: "ImporterCore", path: "Core"),
    .testTarget(name: "ImporterTests", dependencies: ["ImporterCore"], path: "Tests")
])
