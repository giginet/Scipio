// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Wrapper",
    platforms: [.iOS(.v15)],
    products: [.library(name: "Bar", targets: ["Bar"])],
    dependencies: [.package(path: "../DynLib")],
    targets: [.target(name: "Bar", dependencies: [.product(name: "Foo", package: "DynLib")])]
)
