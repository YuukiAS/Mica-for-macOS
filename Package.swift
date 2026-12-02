// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MicaCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MicaCore", targets: ["MicaCore"])
    ],
    targets: [
        .target(name: "MicaCore"),
        .testTarget(name: "MicaCoreTests", dependencies: ["MicaCore"])
    ]
)
