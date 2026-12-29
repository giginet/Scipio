import Foundation
@testable @_spi(Internals) import ScipioKit

struct BinaryFrameworkFixture {
    private static let fixtureDirectory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(components: "Resources", "Fixtures", "BinaryFrameworkLinking")

    let root: URL
    private let fileSystem = LocalFileSystem.default
    private let executor = ProcessExecutor()

    var package: URL { root.appending(component: "Package") }
    var output: URL { root.appending(component: "Output") }

    func create() async throws {
        let binaryFixture = Self.fixtureDirectory.appending(component: "BinaryFramework")
        let framework = root.appending(component: "Actual.framework")
        try fileSystem.copy(from: binaryFixture.appending(component: "Actual.framework"), to: framework)
        try await run([
            "/usr/bin/xcrun", "clang", "-dynamiclib", "-arch", "arm64", "-arch", "x86_64",
            "-mmacosx-version-min=13.0", "-install_name", "@rpath/Actual.framework/Actual",
            binaryFixture.appending(component: "Actual.c").path, "-o", framework.appending(component: "Actual").path,
        ])

        try fileSystem.createDirectory(package, recursive: true)
        try fileSystem.copy(
            from: Self.fixtureDirectory.appending(components: "DirectAlias", "Package.swift"),
            to: package.appending(component: "Package.swift")
        )
        try fileSystem.copy(from: Self.fixtureDirectory.appending(component: "Sources"), to: package.appending(component: "Sources"))
        let artifact = package.appending(component: "Alias.xcframework")
        try await run(["/usr/bin/xcodebuild", "-create-xcframework", "-framework", framework.path, "-output", artifact.path])
    }

    func build(frameworkType: FrameworkType) async throws {
        try await FrameworkLinkingTestSupport.buildPackage(
            packageDirectory: package,
            mode: .createPackage,
            options: .init(
                baseBuildOptions: .init(platforms: .specific([.macOS]), frameworkType: frameworkType),
                frameworkCachePolicies: .disabled,
                resolvedPackagesCachePolicies: .disabled,
                overwrite: true
            ),
            outputDirectory: output
        )
    }

    func slice(for name: String) throws -> URL {
        let artifact = output.appending(component: "\(name).xcframework")
        let slices = try fileSystem.getDirectoryContents(artifact).filter { $0.hasPrefix("macos-") }
        guard slices.count == 1, let slice = slices.first else { throw CocoaError(.fileNoSuchFile) }
        return artifact.appending(component: slice)
    }

    func linkConsumer() async throws -> URL {
        let consumerSource = Self.fixtureDirectory.appending(component: "Consumer.m")
        let executable = root.appending(component: "consumer")
        let names = ["Consumer", "Alias"]
        let slices = try names.map { try slice(for: $0).path }
        let searchPaths = slices.flatMap { ["-F", $0, "-Wl,-rpath,\($0)"] }
        try await run(["/usr/bin/xcrun", "clang", "-fmodules", "-fmodules-cache-path=\(root.appending(component: "ModuleCache").path)"]
                      + searchPaths + [consumerSource.path, "-framework", "Consumer", "-o", executable.path])
        return executable
    }

    func runConsumer() async throws {
        let executable = try await linkConsumer()
        try await run([executable.path])
    }

    private func run(_ arguments: [String]) async throws {
        _ = try await executor.execute(arguments).unwrapOutput()
    }
}
