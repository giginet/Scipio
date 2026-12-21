import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit
@testable import ScipioKitCore

struct RegistryTests {
    @Test(.temporaryDirectory)
    func registryAndCache() async throws {
        // Prepare a consumer and SwiftPM responses for a registry dependency.
        let directory = TemporaryDirectory.url
        let identity = "example.library"
        let version = "1.0.0"
        let registryURL = "https://packages.example.com"
        let targetName = "RegistryLibrary"
        let fixture = try RegistryResolutionFixture(
            at: directory, identity: identity, version: version,
            registryURL: registryURL, targetName: targetName
        )
        let executor = fixture.makeExecutor()
        let manifest = try await ManifestLoader(executor: executor).loadManifest(for: directory)
        let resolver = await PackageResolver(
            packageLocator: fixture, rootManifest: manifest,
            cachePolicies: [], fileSystem: LocalFileSystem.default, executor: executor
        )

        // Resolve the registry package from SwiftPM output.
        let graph = try await resolver.resolve()
        let package = try #require(graph.allPackages.values.first { $0.id.packageIdentity == identity })
        let module = try #require(package.targets.first { $0.name == targetName })
        #expect(package.resolvedPackageKind == .registry(identity))
        #expect(package.pinState == .registry(identity: identity, version: version))
        #expect(module.resolvedModuleType == .swift)
        #expect(await executor.calledArguments.contains { $0.contains("resolve") })

        // Registry cache keys must include the scoped identity and version.
        let target = CacheSystem.CacheTarget(buildProduct: BuildProduct(package: package, target: module), buildOptions: buildOptions())
        let cache = CacheSystem(outputDirectory: directory)
        let dependencyGraph = try DependencyGraph.resolve(Set([target]), id: \.buildProduct.target.name, childIDs: { _ in [] })
        let keys = try await cache.calculateCacheKeys(for: dependencyGraph)
        let key = try #require(keys[target])
        #expect(key.pin == .registry(identity: identity, version: version))
        #expect(key.localPackageCanonicalLocation == nil)
        #expect(key.registryURL == URL(string: registryURL))

        // The saved version file must round-trip and remain valid for the same cache key.
        try await cache.generateVersionFile(for: target, cacheKey: key)
        #expect(try VersionFileDecoder().decode(versionFile: directory.appendingPathComponent(".\(targetName).version")) == key)
        let valid = await cache.existsValidCache(cacheKey: key)
        #expect(valid)

        // The same identity and version from another registry must not restore this cache.
        try fixture.writeMetadata(registry: "https://other.example.com")
        let otherKeys = try await cache.calculateCacheKeys(for: dependencyGraph)
        let otherKey = try #require(otherKeys[target])
        #expect(otherKey.pin == key.pin)
        #expect(try otherKey.calculateChecksum() != key.calculateChecksum())
        #expect(await cache.existsValidCache(cacheKey: otherKey) == false)

        // A different package version or identity must invalidate the saved cache key.
        for pin in [
            Pin.State.registry(identity: identity, version: "1.0.1"),
            .registry(identity: "other.library", version: version),
        ] {
            var changed = key
            changed.pin = pin
            let changedValid = await cache.existsValidCache(cacheKey: changed)
            #expect(!changedValid)
            #expect(try changed.calculateChecksum() != key.calculateChecksum())
        }
    }

    @Test(
        "A registry package requires readable metadata with a registry URL",
        .temporaryDirectory,
        arguments: [nil, "{}", "{", #"{"registry":123}"#] as [String?]
    )
    func registryWithoutMetadataCannotCalculateCacheKey(metadata: String?) async throws {
        let directory = TemporaryDirectory.url
        let identity = "example.library"
        let module = try ResolvedGraphFixtures.resolvedModule(name: "RegistryLibrary")
        var package = try ResolvedGraphFixtures.package(
            identity: identity, targets: [module],
            pinState: .registry(identity: identity, version: "1.0.0")
        )
        package.resolvedPackageKind = .registry(identity)
        package.path = directory.path

        if let metadata {
            try metadata.write(
                to: directory.appendingPathComponent(".registry-metadata"),
                atomically: true, encoding: .utf8
            )
        }

        let target = CacheSystem.CacheTarget(buildProduct: BuildProduct(package: package, target: module), buildOptions: buildOptions())
        let graph = try DependencyGraph.resolve(Set([target]), id: \.buildProduct.target.name, childIDs: { _ in [] })
        let keys = try await CacheSystem(outputDirectory: directory).calculateCacheKeys(for: graph)
        #expect(keys[target] == nil)
    }

    @Test(.temporaryDirectory)
    func registryWithoutPinCannotUseGitRevision() async throws {
        // A tagged Git repository around a registry download must not substitute for its missing pin.
        let directory = TemporaryDirectory.url
        let executor = ProcessExecutor()
        try await executor.execute(["/usr/bin/git", "init", directory.path])
        try await executor.execute([
            "/usr/bin/git", "-C", directory.path, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.com",
            "commit", "--allow-empty", "-m", "Fixture",
        ])
        try await executor.execute(["/usr/bin/git", "-C", directory.path, "tag", "1.0.0"])
        let module = try ResolvedGraphFixtures.resolvedModule(name: "RegistryLibrary")
        var package = try ResolvedGraphFixtures.package(identity: "example.library", targets: [module])
        package.resolvedPackageKind = .registry("example.library")
        package.path = directory.path
        let target = CacheSystem.CacheTarget(buildProduct: BuildProduct(package: package, target: module), buildOptions: buildOptions())
        let graph = try DependencyGraph.resolve(Set([target]), id: \.buildProduct.target.name, childIDs: { _ in [] })
        let keys = try await CacheSystem(outputDirectory: directory).calculateCacheKeys(for: graph)
        #expect(keys[target] == nil)
    }

    @Test(.temporaryDirectory, arguments: [true, false])
    func rebuildsResolvedPackagesWhenRegistryPathChanges(shortPathFirst: Bool) async throws {
        let directory = TemporaryDirectory.url
        let identity = "example.library"
        let version = "2.0.2"
        let registryURL = "https://packages.example.com"
        let targetName = "RegistryLibrary"
        let shortKey = "registry-e76ed1d4"
        let longKey = "registry-e76ed1d4e0a930c2d7eb5ed7321c2d9e"
        let initial = try RegistryResolutionFixture(
            at: directory, identity: identity, version: version, registryURL: registryURL,
            targetName: targetName, directoryKey: shortPathFirst ? shortKey : longKey
        )
        let current = try RegistryResolutionFixture(
            at: directory, identity: identity, version: version, registryURL: registryURL,
            targetName: targetName, directoryKey: shortPathFirst ? longKey : shortKey
        )
        let lockfile = directory.appendingPathComponent("Package.resolved")
        let originalLockfile = try Data(contentsOf: lockfile)
        let packageResolved = try JSONDecoder().decode(PackageResolved.self, from: originalLockfile)
        let cacheKey = try #require(PackageResolver.CacheSystem.cacheKey(for: packageResolved))
        let storage = PackageResolver.LocalDiskCacheStorage(baseURL: initial.resolvedPackagesCacheDirectory)

        func resolve(_ fixture: RegistryResolutionFixture) async throws -> (package: ResolvedPackage, dumpedDependency: Bool) {
            let result = try await fixture.resolveWithProjectCache()
            let package = try #require(result.graph.allPackages.values.first { $0.id.packageIdentity == identity })
            return (package, result.dumpedDependency)
        }

        func expectPackagePath(_ package: ResolvedPackage, in fixture: RegistryResolutionFixture) throws {
            let module = try #require(package.targets.first { $0.name == targetName })
            #expect(package.pinState == .registry(identity: identity, version: version))
            #expect(package.path == fixture.dependencyDirectory.path)
            #expect(module.localPackageURL.path == fixture.dependencyDirectory.path)
        }

        let seeded = try await resolve(initial)
        #expect(seeded.dumpedDependency)
        let seededPackages = try await storage.fetchResolvedPackages(for: cacheKey)
        try expectPackagePath(try #require(seededPackages.first { $0.id.packageIdentity == identity }), in: initial)
        try #require(FileManager.default.fileExists(atPath: initial.dependencyDirectory.path))
        try #require(FileManager.default.fileExists(atPath: current.dependencyDirectory.path))

        let rebuilt = try await resolve(current)
        #expect(rebuilt.dumpedDependency)
        try expectPackagePath(rebuilt.package, in: current)
        let rebuiltPackages = try await storage.fetchResolvedPackages(for: cacheKey)
        try expectPackagePath(try #require(rebuiltPackages.first { $0.id.packageIdentity == identity }), in: current)

        let restored = try await resolve(current)
        #expect(!restored.dumpedDependency)
        try expectPackagePath(restored.package, in: current)
        #expect(try Data(contentsOf: lockfile) == originalLockfile)
    }

    @Test(.temporaryDirectory)
    func rebuildsResolvedPackagesWhenPinIsAdded() async throws {
        let directory = TemporaryDirectory.url
        let registryURL = "https://packages.example.com"
        let initial = try RegistryResolutionFixture(
            at: directory, identity: "example.library", version: "1.0.0",
            registryURL: registryURL, targetName: "RegistryLibrary"
        )
        let seeded = try await initial.resolveWithProjectCache()
        #expect(seeded.dumpedDependency)

        let added = try RegistryResolutionFixture(
            at: directory, identity: "example.added", version: "1.0.0",
            registryURL: registryURL, targetName: "AddedLibrary"
        )
        try initial.writeResolvedFile(dependencies: [initial, added])

        let rebuilt = try await initial.resolveWithProjectCache(including: added)
        #expect(rebuilt.dumpedDependency)
        let addedPackage = try #require(rebuilt.graph.allPackages.values.first { $0.id.packageIdentity == added.identity })
        #expect(addedPackage.path == added.dependencyDirectory.path)
        for (id, package) in seeded.graph.allPackages {
            #expect(rebuilt.graph.allPackages[id]?.path == package.path)
        }

        try initial.writeResolvedFile(dependencies: [added, initial])
        let restored = try await initial.resolveWithProjectCache(including: added)
        #expect(!restored.dumpedDependency)
        #expect(restored.graph.allPackages[addedPackage.id]?.path == added.dependencyDirectory.path)
    }

    private func buildOptions() -> BuildOptions {
        BuildOptions(
            buildConfiguration: .release, isDebugSymbolsEmbedded: false, frameworkType: .dynamic,
            sdks: [.iOS], extraFlags: nil, extraBuildParameters: nil, enableLibraryEvolution: false,
            keepPublicHeadersStructure: false, customFrameworkModuleMapContents: nil, stripStaticDWARFSymbols: false
        )
    }
}

/// Prepares a consumer package and supplies SwiftPM responses for its registry dependency.
private struct RegistryResolutionFixture: PackageLocator {
    static let originHash = "stable-origin-hash"
    let packageDirectory: URL
    let identity: String
    let version: String
    let targetName: String
    let directoryKey: String

    var dependencyDirectory: URL {
        let identityPath = identity.replacingOccurrences(of: ".", with: "/")
        return packageDirectory.appendingPathComponent(".build/registry/downloads/\(directoryKey)/\(identityPath)/\(version)")
    }

    init(at directory: URL, identity: String, version: String, registryURL: String, targetName: String, directoryKey: String = "registry") throws {
        self.packageDirectory = directory
        self.identity = identity
        self.version = version
        self.targetName = targetName
        self.directoryKey = directoryKey
        for (package, target) in [(packageDirectory, "Consumer"), (dependencyDirectory, targetName)] {
            let sources = package.appendingPathComponent("Sources/\(target)")
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try "public struct Library {}".write(to: sources.appendingPathComponent("Library.swift"), atomically: true, encoding: .utf8)
        }
        try writeResolvedFile(dependencies: [self])
        try writeMetadata(registry: registryURL)
    }

    func writeResolvedFile(dependencies: [Self]) throws {
        let pins = dependencies.map { ResolvedFileFixture.Pin(identity: $0.identity, state: .init(version: $0.version)) }
        try JSONEncoder().encode(ResolvedFileFixture(pins: pins))
            .write(to: packageDirectory.appendingPathComponent("Package.resolved"))
    }

    func resolveWithProjectCache(including additionalDependency: Self? = nil) async throws -> (graph: ModulesGraph, dumpedDependency: Bool) {
        let executor = makeExecutor(including: additionalDependency)
        let manifest = try await ManifestLoader(executor: executor).loadManifest(for: packageDirectory)
        let resolver = await PackageResolver(
            packageLocator: self, rootManifest: manifest, cachePolicies: [.project],
            fileSystem: LocalFileSystem.default, executor: executor
        )
        let graph = try await resolver.resolve()
        let dumpedDependency = await executor.calledArguments.contains {
            $0.contains("dump-package") && !$0.contains(packageDirectory.path)
        }
        return (graph, dumpedDependency)
    }

    func makeExecutor(including additionalDependency: Self? = nil) -> StubbableExecutor {
        let dependencies = additionalDependency.map { [self, $0] } ?? [self]
        return StubbableExecutor { arguments in
            StubbableExecutorResult(arguments: arguments, success: try response(for: arguments, dependencies: dependencies))
        }
    }

    private func response(for arguments: [String], dependencies: [Self]) throws -> String {
        switch Array(arguments.prefix(4)) {
        case ["/usr/bin/xcrun", "swift", "package", "resolve"]:
            return ""
        case ["/usr/bin/xcrun", "swift", "package", "show-dependencies"]:
            return try dependencyTree(dependencies: dependencies)
        case ["/usr/bin/xcrun", "swift", "package", "dump-package"]:
            guard let index = arguments.firstIndex(of: "--package-path"), arguments.indices.contains(index + 1) else {
                throw FixtureError.unexpectedCommand(arguments)
            }
            let path = arguments[index + 1]
            if path == packageDirectory.path {
                return try consumerManifest(dependencies: dependencies)
            }
            if let dependency = dependencies.first(where: { $0.dependencyDirectory.path == path }) {
                return try dependency.dependencyManifest()
            }
            throw FixtureError.unexpectedCommand(arguments)
        default:
            throw FixtureError.unexpectedCommand(arguments)
        }
    }

    private func consumerManifest(dependencies: [Self]) throws -> String {
        try json(ManifestFixture(
            name: "Consumer", packageKind: .init(root: [packageDirectory.path]),
            dependencies: dependencies.map {
                .init(registry: [.init(identity: $0.identity, requirement: .init(exact: [$0.version]))])
            },
            products: [],
            targets: [.init(name: "Consumer", dependencies: dependencies.map { .init(name: $0.targetName, package: $0.identity) })]
        ))
    }

    private func dependencyManifest() throws -> String {
        // dump-package reports root even for a downloaded registry dependency.
        try json(ManifestFixture(
            name: targetName, packageKind: .init(root: [dependencyDirectory.path]),
            dependencies: [], products: [.init(name: targetName, targets: [targetName])], targets: [.init(name: targetName)]
        ))
    }

    private func dependencyTree(dependencies: [Self]) throws -> String {
        try json(DependencyFixture(
            identity: "consumer", name: "Consumer", url: packageDirectory.path,
            version: "unspecified", path: packageDirectory.path,
            dependencies: dependencies.map {
                .init(
                    identity: $0.identity, name: $0.targetName, url: $0.identity,
                    version: $0.version, path: $0.dependencyDirectory.path, dependencies: []
                )
            }
        ))
    }

    private func json(_ value: some Encodable) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    func writeMetadata(registry: String) throws {
        try JSONEncoder().encode(RegistryMetadataFixture(registry: registry))
            .write(to: dependencyDirectory.appendingPathComponent(".registry-metadata"))
    }

    private struct ResolvedFileFixture: Encodable {
        let version = 3
        let originHash = RegistryResolutionFixture.originHash
        let pins: [Pin]

        struct Pin: Encodable {
            let identity: String
            let kind = "registry"
            let location = ""
            let state: State
        }

        struct State: Encodable {
            let version: String
        }
    }

    private struct RegistryMetadataFixture: Encodable {
        let registry: String
    }

    private struct DependencyFixture: Encodable {
        let identity: String
        let name: String
        let url: String
        let version: String
        let path: String
        let dependencies: [Self]
    }

    private struct ManifestFixture: Encodable {
        let name: String
        var toolsVersion = ToolsVersion()
        let packageKind: PackageKind
        let dependencies: [Dependency]
        let products: [Product]
        let targets: [Target]

        struct ToolsVersion: Encodable {
            let version = "6.0.0"

            enum CodingKeys: String, CodingKey {
                case version = "_version"
            }
        }

        struct PackageKind: Encodable {
            let root: [String]
        }

        struct Dependency: Encodable {
            let registry: [Registry]
        }

        struct Registry: Encodable {
            let identity: String
            let requirement: Requirement
            let productFilter: String? = nil

            enum CodingKeys: String, CodingKey {
                case identity, requirement, productFilter
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(identity, forKey: .identity)
                try container.encode(requirement, forKey: .requirement)
                try container.encodeNil(forKey: .productFilter)
            }
        }

        struct Requirement: Encodable {
            let exact: [String]
        }

        struct Product: Encodable {
            let name: String
            let targets: [String]
            let type = ProductType()

            struct ProductType: Encodable {
                let library = ["automatic"]
            }
        }

        struct Target: Encodable {
            let name: String
            let type = "regular"
            let packageAccess = false
            var dependencies: [ProductDependency] = []
            let resources: [String] = []
            let exclude: [String] = []
            let settings: [String] = []
        }

        struct ProductDependency: Encodable {
            let name: String
            let package: String

            enum CodingKeys: String, CodingKey {
                case product
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                var product = container.nestedUnkeyedContainer(forKey: .product)
                try product.encode(name)
                try product.encode(package)
                try product.encodeNil()
                try product.encodeNil()
            }
        }
    }

    private enum FixtureError: Error {
        case unexpectedCommand([String])
    }
}
