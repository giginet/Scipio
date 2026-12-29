// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Fixture",
    platforms: [.macOS(.v13)],
    products: [.library(name: "Consumer", targets: ["Consumer"])],
    targets: [
        .target(name: "Consumer", dependencies: [.target(name: "Alias", condition: .when(platforms: [.macOS]))]),
        .binaryTarget(name: "Alias", path: "Alias.xcframework"),
    ]
)
