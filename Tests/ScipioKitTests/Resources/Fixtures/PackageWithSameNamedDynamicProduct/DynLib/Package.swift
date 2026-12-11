// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "DynLib",
    platforms: [.iOS(.v15)],
    products: [.library(name: "Foo", type: .dynamic, targets: ["Foo"])],
    targets: [.target(name: "Foo")]
)
