// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "PackageWithSameNamedDynamicProduct",
    platforms: [.iOS(.v15)],
    dependencies: [.package(path: "Wrapper")],
    targets: [.target(name: "Input", dependencies: [.product(name: "Bar", package: "Wrapper")])]
)
