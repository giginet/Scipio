// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PackageWithSimulatorOnlyCompileError",
    platforms: [.iOS(.v14)],
    products: [.library(name: "SimulatorOnlyCompileError", targets: ["SimulatorOnlyCompileError"])],
    targets: [.target(name: "SimulatorOnlyCompileError")]
)
