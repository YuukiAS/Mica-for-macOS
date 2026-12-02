// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClickMateCoreBaseline",
    platforms: [.macOS(.v15)],
    products: [.library(name: "ClickMateCoreBaseline", targets: ["ClickMateCoreBaseline"])],
    targets: [
        .target(name: "ClickMateCoreBaseline"),
        .testTarget(name: "ClickMateCoreBaselineTests", dependencies: ["ClickMateCoreBaseline"])
    ]
)
