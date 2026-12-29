// swift-tools-version: 6.0
import PackageDescription

// The same header layout as https://github.com/firebase/nanopb
let package = Package(
    name: "ClangPackageWithForwardingHeaders",
    platforms: [.iOS(.v14)],
    products: [.library(name: "some_lib", targets: ["some_lib"])],
    targets: [
        .target(
            name: "some_lib",
            path: ".",
            sources: ["a.h", "b.h", "b.c"],
            publicHeadersPath: "include"
        ),
    ]
)
