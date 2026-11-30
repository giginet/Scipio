import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit

struct BuildToolPluginResolutionTests {
    @Test("Package aliases resolve external plugins and ordinary products", .temporaryDirectory, arguments: [false, true])
    func aliasedPackageDependencies(usesSourceControl: Bool) async throws {
        let root = TemporaryDirectory.url
        let generator = root.appending(component: "generator-tools")
        let consumer = root.appending(component: "Consumer")
        let fileSystem = LocalFileSystem.default
        try fileSystem.writeFileContents(generator.appending(component: "Package.swift"), data: Data("""
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(name: "GeneratorActualName", products: [
            .plugin(name: "GenerateSources", targets: ["GeneratorPlugin"]),
            .library(name: "RuntimeSupport", targets: ["Support"])
        ], targets: [
            .plugin(name: "GeneratorPlugin", capability: .buildTool()),
            .target(name: "Support")
        ])
        """.utf8))
        try fileSystem.writeFileContents(
            generator.appending(components: "Plugins", "GeneratorPlugin", "Plugin.swift"), data: Data("import PackagePlugin".utf8)
        )
        try fileSystem.writeFileContents(
            generator.appending(components: "Sources", "Support", "Support.swift"), data: Data("struct Support {}".utf8)
        )
        if usesSourceControl {
            let executor = ProcessExecutor()
            for arguments in [
                ["init", "-q", "-b", "main"], ["add", "."],
                ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "Fixture"],
            ] {
                _ = try await executor.execute(["/usr/bin/git", "-C", generator.path] + arguments).unwrapOutput()
            }
        }
        let location = usesSourceControl ? "url: \"../generator-tools\", branch: \"main\"" : "path: \"../generator-tools\""
        try fileSystem.writeFileContents(consumer.appending(component: "Package.swift"), data: Data("""
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(name: "Consumer", products: [.library(name: "Library", targets: ["Library"])],
            dependencies: [.package(name: "CodegenAlias", \(location))], targets: [
                .target(name: "Library", dependencies: [.product(name: "RuntimeSupport", package: "CodegenAlias")],
                    plugins: [.plugin(name: "GenerateSources", package: "CodegenAlias")])
            ])
        """.utf8))
        try fileSystem.writeFileContents(
            consumer.appending(components: "Sources", "Library", "Library.swift"), data: Data("struct Library {}".utf8)
        )

        let package = try await DescriptionPackage(
            packageDirectory: consumer, mode: .createPackage, resolvedPackagesCachePolicies: [], onlyUseVersionsFromResolvedFile: false
        )

        let library = try #require(package.graph.module(for: "Library"))
        let plugin = try #require(library.pluginDependencies.first?.product)
        #expect(plugin.name == "GenerateSources")
        #expect(plugin.modules.map(\.name) == ["GeneratorPlugin"])
        #expect(plugin.packageID.packageIdentity == "generator-tools")
        let runtime = try #require(library.dependencies.first?.product)
        #expect(runtime.name == "RuntimeSupport")
        #expect(runtime.modules.map(\.name) == ["Support"])
        #expect(runtime.packageID == plugin.packageID)
    }

    @Test("Local build tool plugins are resolved without becoming runtime framework dependencies", .temporaryDirectory)
    func localPluginDependencies() async throws {
        let root = TemporaryDirectory.url
        let fileSystem = LocalFileSystem.default
        try fileSystem.writeFileContents(root.appending(component: "Package.swift"), data: Data("""
        // swift-tools-version: 6.0
        import PackageDescription
        import CompilerPluginSupport
        let package = Package(name: "Fixture", products: [.library(name: "Library", targets: ["Library"])], targets: [
            .macro(name: "Macro", plugins: [.plugin(name: "GenerateSources")]),
            .target(name: "Library", dependencies: ["Macro"]),
            .plugin(name: "GenerateSources", capability: .buildTool(), dependencies: ["Generator"]),
            .executableTarget(name: "Generator", dependencies: ["HostSupport"]),
            .target(name: "HostSupport")
        ])
        """.utf8))
        for name in ["Macro", "Library", "Generator", "HostSupport"] {
            let source = root.appending(components: "Sources", name, "Source.swift")
            try fileSystem.writeFileContents(source, data: Data("struct Fixture {}".utf8))
        }
        let pluginSource = root.appending(components: "Plugins", "GenerateSources", "Plugin.swift")
        try fileSystem.writeFileContents(pluginSource, data: Data("import PackagePlugin".utf8))

        let package = try await DescriptionPackage(
            packageDirectory: root, mode: .createPackage, resolvedPackagesCachePolicies: [], onlyUseVersionsFromResolvedFile: false
        )
        let macro = try #require(package.graph.module(for: "Macro"))
        #expect(macro.dependencies.isEmpty)
        let plugin = try #require(macro.pluginDependencies.first?.module)
        #expect(plugin.name == "GenerateSources")
        let generator = try #require(plugin.dependencies.first?.module)
        #expect(generator.underlying.type == .executable)
        #expect(generator.dependencies.first?.module?.name == "HostSupport")
        #expect(try package.resolveBuildProductDependencyGraph().allNodes.map(\.value.target.name) == ["Library"])
    }
}
