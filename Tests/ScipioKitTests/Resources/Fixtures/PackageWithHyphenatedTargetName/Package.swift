// swift-tools-version: 5.7
import PackageDescription

let package = Package(
    name: "PackageWithHyphenatedTargetName",
    platforms: [.iOS(.v13)],
    products: [
        .library(name: "My-Library", targets: ["My-Library"]),
    ],
    targets: [
        // The module name (c99name) is `My_Library`, so the framework and its dSYM are `My_Library.framework(.dSYM)`.
        .target(name: "My-Library"),
    ]
)
