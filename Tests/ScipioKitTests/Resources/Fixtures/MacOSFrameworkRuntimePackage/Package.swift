// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sample",
    platforms: [.macOS(.v13), .iOS(.v13)],
    products: [.library(name: "Sample", targets: ["Sample"])],
    targets: [
        .target(name: "Sample", dependencies: ["Helper"], resources: [.copy("message.txt")]),
        .target(name: "Helper"),
    ]
)
