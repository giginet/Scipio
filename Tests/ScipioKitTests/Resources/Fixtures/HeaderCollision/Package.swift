// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HeaderCollision",
    platforms: [.iOS(.v14)],
    products: [.library(name: "HeaderCollision", targets: ["HeaderCollision"])],
    targets: [.target(name: "HeaderCollision", publicHeadersPath: "include")]
)
