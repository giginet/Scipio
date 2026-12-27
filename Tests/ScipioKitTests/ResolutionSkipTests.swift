import CacheStorage
import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit
@testable import ScipioKitCore

struct ResolutionSkipTests {
    private let fileSystem = LocalFileSystem.default

    @Test("Uses an up-to-date cache without resolving", .temporaryDirectory)
    func usesCacheWithoutResolving() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        let (resolved, _) = try await fixture.loadPackage()
        try fixture.removeBuildDirectory()

        let (skipped, executor) = try await fixture.loadPackage()

        #expect(await executor.count(of: "resolve") == 0)
        #expect(await executor.count(of: "show-dependencies") == 0)
        #expect(!fileSystem.exists(fixture.checkoutsDirectory))
        #expect(skipped.graph.rootPackage == resolved.graph.rootPackage)
        #expect(skipped.graph.allPackages == resolved.graph.allPackages)
        #expect(skipped.graph.allModules == resolved.graph.allModules)
    }

    @Test("Resolves on demand after skipping", .temporaryDirectory)
    func resolvesOnDemand() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        let (package, executor) = try await fixture.loadPackageFromCache()

        try await package.ensureResolved()

        #expect(await executor.count(of: "resolve") == 1)
        #expect(fileSystem.exists(fixture.checkoutsDirectory))
    }

    @Test("Does not resolve again if packages are already resolved", .temporaryDirectory)
    func ensureResolvedIsNoOpAfterResolution() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        let (package, executor) = try await fixture.loadPackage()

        try await package.ensureResolved()

        #expect(await executor.count(of: "resolve") == 1)
    }

    @Test("Always resolves when disabled or in the create mode", .temporaryDirectory, arguments: [
        (.prepareDependencies, false),
        (.createPackage, true),
    ] as [(Runner.Mode, Bool)])
    func resolvesUnlessRequestedInPrepareMode(mode: Runner.Mode, skipsResolution: Bool) async throws {
        let fixture = try await ResolutionSkipFixture.make()
        _ = try await fixture.loadPackage()

        let (_, executor) = try await fixture.loadPackage(mode: mode, skipsResolution: skipsResolution)

        #expect(await executor.count(of: "resolve") == 1)
    }

    @Test("Replaces a cache written for another location", .temporaryDirectory)
    func replacesCacheOfMovedRoot() async throws {
        let original = try await ResolutionSkipFixture.make()
        _ = try await original.loadPackage()
        let moved = try original.copyingRoot(to: "MovedRoot")

        let (_, firstExecutor) = try await moved.loadPackage()
        let (_, secondExecutor) = try await moved.loadPackage()

        #expect(await firstExecutor.count(of: "resolve") == 1)
        #expect(await secondExecutor.count(of: "resolve") == 0)
    }

    @Test("Resolves again only if the evaluated root manifest changes", .temporaryDirectory, arguments: [
        ("// changed", 0),
        ("package.platforms = [.macOS(.v14)]", 1),
    ])
    func resolvesAfterManifestChange(addedLine: String, resolveCount: Int) async throws {
        let fixture = try await ResolutionSkipFixture.make()
        _ = try await fixture.loadPackage()
        let manifestURL = fixture.rootDirectory.appending(component: "Package.swift")
        try fileSystem.writeFileContents(manifestURL, data: fileSystem.readFileContents(manifestURL) + Data("\n\(addedLine)\n".utf8))

        let (_, executor) = try await fixture.loadPackage()

        #expect(await executor.count(of: "resolve") == resolveCount)
    }

    @Test("Resolves only if a framework is missing from the cache", .temporaryDirectory, arguments: [
        (["First", "SomeBinary"], 0),
        (["First"], 1),
    ] as [(Set<String>, Int)])
    func producerResolvesOnlyOnCacheMiss(cachedFrameworks: Set<String>, resolveCount: Int) async throws {
        let fixture = try await ResolutionSkipFixture.make()
        let (package, executor) = try await fixture.loadPackageFromCache()
        let output = TemporaryDirectory.url.appending(component: "output")
        let storage = NamedFrameworkStorage(names: cachedFrameworks)

        try await FrameworkProducer(
            descriptionPackage: package,
            buildOptions: makeBuildOptions(),
            buildOptionsMatrix: [:],
            cachePolicies: [.init(storage: storage, actors: [.consumer])],
            overwrite: false,
            outputDir: output
        ).produce()

        #expect(await executor.count(of: "resolve") == resolveCount)
        #expect(fileSystem.exists(output.appending(component: "First.xcframework")))
        #expect(fileSystem.exists(output.appending(component: "SomeBinary.xcframework")))
    }

    @Test("Resolves before building a macro", .temporaryDirectory)
    func macroProducerResolvesBeforeBuild() async throws {
        let fixture = try await ResolutionSkipFixture.make(includesMacro: true)
        let (package, executor) = try await fixture.loadPackageFromCache()
        let plan = try MacroBuildPlan(graph: package.resolveBuildProductDependencyGraph(), buildOptions: makeBuildOptions())
        let checkouts = fixture.checkoutsDirectory
        let buildExecutor = StubbableExecutor { arguments in
            guard arguments.contains("build") else {
                return StubbableExecutorResult(arguments: arguments, success: "stub")
            }
            #expect(LocalFileSystem.default.exists(checkouts))
            throw BuildStopped()
        }
        let producer = MacroPluginProducer(
            package: package,
            outputDirectory: TemporaryDirectory.url.appending(component: "macros"),
            destinationSDK: .macOS,
            policies: [],
            executor: buildExecutor
        )
        let plugins = try await producer.planPlugins(plan)
        try #require(await executor.count(of: "resolve") == 0)

        await #expect(throws: BuildStopped.self) {
            try await producer.produce(plan, plugins: plugins)
        }

        #expect(await executor.count(of: "resolve") == 1)
    }

    private func makeBuildOptions() -> BuildOptions {
        BuildOptions(
            buildConfiguration: .release,
            isDebugSymbolsEmbedded: false,
            frameworkType: .dynamic,
            sdks: [.macOS],
            extraFlags: nil,
            extraBuildParameters: nil,
            enableLibraryEvolution: false,
            keepPublicHeadersStructure: false,
            customFrameworkModuleMapContents: nil,
            stripStaticDWARFSymbols: false
        )
    }
}

private struct BuildStopped: Error {}

// Depends on a tagged local repository so that SwiftPM resolves it without network access.
private struct ResolutionSkipFixture {
    let rootDirectory: URL
    let cacheDirectory: URL

    var checkoutsDirectory: URL { rootDirectory.appending(components: ".build", "checkouts") }

    static func make(includesMacro: Bool = false) async throws -> Self {
        let fileSystem = LocalFileSystem.default
        let directory = TemporaryDirectory.url
        let library = directory.appending(component: "Library")
        let root = directory.appending(component: "Root")
        let binary = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(components: "Resources", "Fixtures", "BinaryPackage", "SomeBinary.zip")

        try fileSystem.createDirectory(library, recursive: true)
        var targets = ["First", "SomeBinary"].map { #".binaryTarget(name: "\#($0)", path: "\#($0).zip")"# }
        for name in ["First", "SomeBinary"] {
            try fileSystem.copy(from: binary, to: library.appending(component: "\(name).zip"))
        }
        var productTargets = ["First", "SomeBinary"]
        if includesMacro {
            targets += [#".macro(name: "Plugin")"#, #".target(name: "UsesMacro", dependencies: ["Plugin"])"#]
            productTargets.append("UsesMacro")
            try fileSystem.writeFileContents(
                library.appending(components: "Sources", "Plugin", "Plugin.swift"),
                string: "@main struct Plugin { static func main() {} }"
            )
            try fileSystem.writeFileContents(
                library.appending(components: "Sources", "UsesMacro", "UsesMacro.swift"),
                string: "public struct UsesMacro {}"
            )
        }
        try fileSystem.writeFileContents(library.appending(component: "Package.swift"), string: """
        // swift-tools-version: 6.0
        import PackageDescription
        import CompilerPluginSupport
        let package = Package(
            name: "Library",
            platforms: [.macOS(.v13)],
            products: [.library(name: "Library", targets: \(productTargets))],
            targets: [\(targets.joined(separator: ", "))]
        )
        """)
        try await commitAndTag(library)

        try fileSystem.writeFileContents(root.appending(components: "Sources", "Root", "Root.swift"), string: "")
        try fileSystem.writeFileContents(root.appending(component: "Package.swift"), string: """
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(
            name: "Root",
            platforms: [.macOS(.v13)],
            dependencies: [.package(url: "\(library.absoluteString)", exact: "1.0.0")],
            targets: [.target(name: "Root", dependencies: [.product(name: "Library", package: "Library")])]
        )
        """)
        return Self(rootDirectory: root, cacheDirectory: directory.appending(component: "ResolvedPackages"))
    }

    func loadPackage(
        mode: Runner.Mode = .prepareDependencies,
        skipsResolution: Bool = true
    ) async throws -> (DescriptionPackage, RecordingExecutor) {
        let executor = RecordingExecutor()
        let package = try await DescriptionPackage(
            packageDirectory: rootDirectory,
            mode: mode,
            resolvedPackagesCachePolicies: [.localDisk(baseURL: cacheDirectory)],
            onlyUseVersionsFromResolvedFile: false,
            skipsResolutionIfPossible: skipsResolution,
            executor: executor
        )
        return (package, executor)
    }

    func loadPackageFromCache() async throws -> (DescriptionPackage, RecordingExecutor) {
        _ = try await loadPackage()
        try removeBuildDirectory()
        let (package, executor) = try await loadPackage()
        try #require(await executor.count(of: "resolve") == 0)
        return (package, executor)
    }

    func removeBuildDirectory() throws {
        try LocalFileSystem.default.removeFileTree(rootDirectory.appending(component: ".build"))
    }

    func copyingRoot(to name: String) throws -> Self {
        let destination = rootDirectory.deletingLastPathComponent().appending(component: name)
        try removeBuildDirectory()
        try LocalFileSystem.default.copy(from: rootDirectory, to: destination)
        return Self(rootDirectory: destination, cacheDirectory: cacheDirectory)
    }

    private static func commitAndTag(_ directory: URL) async throws {
        let git = ["/usr/bin/xcrun", "git", "-C", directory.path(percentEncoded: false)]
        let user = ["-c", "user.name=Scipio Tests", "-c", "user.email=scipio@example.com"]
        for command in [["init"], ["add", "."], user + ["commit", "-m", "Initial commit"], ["tag", "1.0.0"]] {
            try await ProcessExecutor().execute(git + command)
        }
    }
}

private actor RecordingExecutor: Executor {
    private let base = ProcessExecutor(errorDecoder: StandardOutputDecoder())
    private var commands: [[String]] = []

    func execute(_ arguments: [String], environment: [String: String]?) async throws -> any ExecutorResult {
        commands.append(arguments)
        return try await base.execute(arguments, environment: environment)
    }

    func count(of subcommand: String) -> Int {
        commands.count { $0.contains(subcommand) }
    }
}

// Finds frameworks by name because the cache key of a local repository contains the location of its checkout.
private struct NamedFrameworkStorage: FrameworkCacheStorage {
    let names: Set<String>
    let displayName = "NamedFrameworkStorage"
    let parallelNumber: Int? = 1

    func existsValidCache(for cacheKey: some CacheKey) async throws -> Bool {
        names.contains(cacheKey.targetName)
    }

    func fetchArtifacts(for cacheKey: some CacheKey, to destinationDir: URL) async throws {
        let framework = destinationDir.appending(component: cacheKey.frameworkName)
        try LocalFileSystem.default.createDirectory(framework, recursive: true)
    }

    func cacheFramework(_ frameworkPath: URL, for cacheKey: some CacheKey) async throws {}
}
