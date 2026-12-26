import Foundation
@testable @_spi(Internals) import ScipioKit
import ScipioKitCore
import Testing
import CacheStorage

package let packageURL = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .appending(components: "Resources", "Fixtures", "TestingPackage")
private let fileSystem: LocalFileSystem = .default

struct PackageResolverCacheSystemTests {
    @Test(
        "Caches resolved packages to cache storages",
        .sharedResolvedPackagesTrait,
        arguments: CachePolicyKind.allCases
    )
    func cacheResolvedPackages(kinds: [CachePolicyKind]) async throws {
        let testContext = try #require(TestContext.shared)
        let originHash = try #require(testContext.originHash)
        let entries = CachePolicyEntry.entries(for: kinds, context: testContext)

        defer {
            entries.cleanup(using: fileSystem)
        }

        let cacheSystem = PackageResolver.CacheSystem(
            fileSystem: fileSystem,
            packageLocator: testContext.packageLocation,
            cachePolicies: entries.map(\.cachePolicy)
        )

        await cacheSystem.cacheResolvedPackages(testContext.resolvedPackages, for: originHash)

        #expect(
            try await entries.allHaveValidCache(
                for: originHash,
                packageLocator: testContext.packageLocation,
                fileSystem: fileSystem
            )
        )
    }

    @Test(
        "Returns noCache when no resolved packages cache exists",
        .sharedResolvedPackagesTrait,
        arguments: CachePolicyKind.allCases
    )
    func returnsNoCacheWhenCacheDoesNotExist(kinds: [CachePolicyKind]) async throws {
        let testContext = try #require(TestContext.shared)
        let originHash = try #require(testContext.originHash)
        let entries = CachePolicyEntry.entries(for: kinds, context: testContext)

        defer {
            entries.cleanup(using: fileSystem)
        }

        let cacheSystem = PackageResolver.CacheSystem(
            fileSystem: fileSystem,
            packageLocator: testContext.packageLocation,
            cachePolicies: entries.map(\.cachePolicy)
        )

        let result = await cacheSystem.restoreCacheIfPossible(for: originHash, validating: { $0 })

        switch result {
        case .restored, .failed:
            Issue.record("Should have returned .noCache, but instead got \(result)")
        default: break
        }
    }

    @Test(
        "Returns valid cache when a resolved packages cache exists",
        .sharedResolvedPackagesTrait,
        arguments: CachePolicyKind.allCases
    )
    func returnsValidCacheWhenCacheDoesExist(kinds: [CachePolicyKind]) async throws {
        let testContext = try #require(TestContext.shared)
        let originHash = try #require(testContext.originHash)
        let entries = CachePolicyEntry.entries(for: kinds, context: testContext)

        defer {
            entries.cleanup(using: fileSystem)
        }

        let cacheSystem = PackageResolver.CacheSystem(
            fileSystem: fileSystem,
            packageLocator: testContext.packageLocation,
            cachePolicies: entries.map(\.cachePolicy)
        )

        await cacheSystem.cacheResolvedPackages(testContext.resolvedPackages, for: originHash)
        let result = await cacheSystem.restoreCacheIfPossible(for: originHash, validating: { $0 })

        switch result {
        case .restored(let resolvedPackages):
            #expect(testContext.resolvedPackages == resolvedPackages)
        case .noCache:
            Issue.record("Should have returned a cache, but instead got .noCache")
        case .failed(let localizedError):
            Issue.record("Should have returned a cache, but instead got a failure with error: \(localizedError)")
        }
    }

    @Test("Shares restored resolved packages to other cache storages", .sharedResolvedPackagesTrait)
    func sharesResolvedPackagesAcrossStorages() async throws {
        let testContext = try #require(TestContext.shared)
        let originHash = try #require(testContext.originHash)

        let projectCacheEntry = CachePolicyEntry.project(context: testContext)
        let localDiskCacheEntry = CachePolicyEntry.localDisk(context: testContext)

        let entries: [CachePolicyEntry] = [projectCacheEntry, localDiskCacheEntry, .inMemory()]

        defer {
            entries.cleanup(using: fileSystem)
        }

        let cacheSystem = PackageResolver.CacheSystem(
            fileSystem: fileSystem,
            packageLocator: testContext.packageLocation,
            cachePolicies: entries.map(\.cachePolicy)
        )

        await cacheSystem.cacheResolvedPackages(testContext.resolvedPackages, for: originHash)

        projectCacheEntry.cleanup(fileSystem)
        localDiskCacheEntry.cleanup(fileSystem)

        let result = await cacheSystem.restoreCacheIfPossible(for: originHash, validating: { $0 })

        #expect(
            try await [projectCacheEntry, localDiskCacheEntry].allHaveValidCache(
                for: originHash,
                packageLocator: testContext.packageLocation,
                fileSystem: fileSystem
            )
        )

        switch result {
        case .restored(let resolvedPackages):
            #expect(testContext.resolvedPackages == resolvedPackages)
        case .noCache:
            Issue.record("Should have returned a cache, but instead got .noCache")
        case .failed(let localizedError):
            Issue.record("Should have returned a cache, but instead got a failure with error: \(localizedError)")
        }
    }

    @Test(arguments: [true, false])
    func sharesOnlyValidatedResolvedPackages(hasLaterValidCache: Bool) async throws {
        let originHash = "stable-origin-hash"
        let current = try ResolvedGraphFixtures.package(targets: [])
        var stale = current
        stale.path += "-previous"

        let rejectedStorage = InMemoryCacheStorage()
        let validStorage = InMemoryCacheStorage()
        let missingStorage = InMemoryCacheStorage()
        let laterStorage = InMemoryCacheStorage()
        try await rejectedStorage.cacheResolvedPackages([stale], for: originHash)
        try await validStorage.cacheResolvedPackages([current], for: originHash)
        try await laterStorage.cacheResolvedPackages([stale], for: originHash)

        let storages = hasLaterValidCache
            ? [rejectedStorage, validStorage, missingStorage, laterStorage]
            : [rejectedStorage, missingStorage]
        let cacheSystem = PackageResolver.CacheSystem(
            fileSystem: fileSystem,
            packageLocator: PackageLocation(packageDirectory: packageURL),
            cachePolicies: storages.map {
                .init(storage: .custom(ValueCacheStorage(storage: $0)), actors: [.producer, .consumer])
            }
        )
        let result = await cacheSystem.restoreCacheIfPossible(for: originHash) { packages in
            packages.first?.path == current.path ? packages : nil
        }

        if hasLaterValidCache {
            guard case let .restored(packages) = result else {
                Issue.record("Expected the later valid cache")
                return
            }
            #expect(packages.map(\.path) == [current.path])
            #expect(await rejectedStorage.caches[originHash]?.map(\.path) == [current.path])
            #expect(await missingStorage.caches[originHash]?.map(\.path) == [current.path])
            #expect(await laterStorage.caches[originHash]?.map(\.path) == [stale.path])
            #expect(await laterStorage.fetchCount == 0)
        } else {
            guard case .noCache = result else {
                Issue.record("Expected a cache miss")
                return
            }
            #expect(await missingStorage.caches[originHash] == nil)
        }
    }

    @Test
    func sharesResolvedPackagesOnlyWithWritableCaches() async throws {
        let originHash = "stable-origin-hash"
        let current = try ResolvedGraphFixtures.package(targets: [])
        var stale = current
        stale.path += "-previous"

        let staleConsumer = InMemoryCacheStorage()
        let emptyConsumer = InMemoryCacheStorage()
        let validConsumer = InMemoryCacheStorage()
        let writableCache = InMemoryCacheStorage()
        try await staleConsumer.cacheResolvedPackages([stale], for: originHash)
        try await validConsumer.cacheResolvedPackages([current], for: originHash)

        let cacheSystem = PackageResolver.CacheSystem(
            fileSystem: fileSystem,
            packageLocator: PackageLocation(packageDirectory: packageURL),
            cachePolicies: [
                .init(storage: .custom(staleConsumer), actors: [.consumer]),
                .init(storage: .custom(emptyConsumer), actors: [.consumer]),
                .init(storage: .custom(validConsumer), actors: [.consumer]),
                .init(storage: .custom(writableCache), actors: [.consumer, .producer]),
            ]
        )
        let result = await cacheSystem.restoreCacheIfPossible(for: originHash) { packages in
            packages.first?.path == current.path ? packages : nil
        }

        guard case let .restored(packages) = result else {
            Issue.record("Expected the later valid cache")
            return
        }
        #expect(packages.map(\.path) == [current.path])
        #expect(await staleConsumer.fetchCount == 1)
        #expect(await staleConsumer.caches[originHash]?.map(\.path) == [stale.path])
        #expect(await emptyConsumer.caches[originHash] == nil)
        #expect(await writableCache.caches[originHash]?.map(\.path) == [current.path])
    }

    @Test(.temporaryDirectory)
    func consumerOnlyDiskCacheKeepsUnsupportedSnapshot() async throws {
        let directory = TemporaryDirectory.url
        let originHash = "unsupported-cache"
        let fileURL = directory.appendingPathComponent("ResolvedPackages_\(originHash).json")
        let snapshot = Data(#"{"formatVersion":99,"modules":[],"products":[],"packages":[]}"#.utf8)
        try fileSystem.writeFileContents(fileURL, data: snapshot)

        let cacheSystem = PackageResolver.CacheSystem(
            fileSystem: fileSystem,
            packageLocator: PackageLocation(packageDirectory: directory),
            cachePolicies: [.init(storage: .localDisk(baseURL: directory), actors: [.consumer])]
        )
        let result = await cacheSystem.restoreCacheIfPossible(for: originHash, validating: { $0 })
        guard case .noCache = result else {
            Issue.record("Expected an unsupported cache miss")
            return
        }
        #expect(try fileSystem.readFileContents(fileURL) == snapshot)
    }

    enum CachePolicyKind: Sendable {
        case project
        case localDisk
        case inMemory

        static let allCases: [[Self]] = [
            [.project],
            [.localDisk],
            [.inMemory],
            [.project, .localDisk, .inMemory],
        ]
    }

    /// Represents a cache policy configuration with cleanup logic for testing.
    struct CachePolicyEntry: Sendable {
        let cachePolicy: Runner.Options.ResolvedPackagesCachePolicy
        let cleanup: @Sendable (any FileSystem) -> Void

        fileprivate static func entries(for kinds: [CachePolicyKind], context: TestContext) -> [CachePolicyEntry] {
            kinds.map { kind in
                switch kind {
                case .project:
                    project(context: context)
                case .localDisk:
                    localDisk(context: context)
                case .inMemory:
                    inMemory()
                }
            }
        }

        fileprivate static func project(context: TestContext) -> CachePolicyEntry {
            CachePolicyEntry(
                cachePolicy: .project,
                cleanup: { fileSystem in
                    try? fileSystem.removeFileTree(context.packageLocation.resolvedPackagesCacheDirectory)
                }
            )
        }

        fileprivate static func localDisk(context: TestContext) -> CachePolicyEntry {
            CachePolicyEntry(
                cachePolicy: .localDisk(baseURL: context.localDiskCacheDirectory),
                cleanup: { fileSystem in
                    try? fileSystem.removeFileTree(context.localDiskCacheDirectory)
                }
            )
        }

        static func inMemory() -> CachePolicyEntry {
            CachePolicyEntry(
                cachePolicy: .init(storage: .custom(InMemoryCacheStorage()), actors: [.producer, .consumer]),
                cleanup: { _ in }
            )
        }
    }
}

extension [PackageResolverCacheSystemTests.CachePolicyEntry] {
    /// Cleans up all cache entries.
    func cleanup(using fileSystem: some FileSystem) {
        forEach { $0.cleanup(fileSystem) }
    }

    /// Returns true if all cache entries have valid cached data for the given origin hash.
    func allHaveValidCache(
        for originHash: String,
        packageLocator: some PackageLocator,
        fileSystem: some FileSystem,
    ) async throws -> Bool {
        try await asyncAllSatisfy {
            try await $0.cachePolicy
                .buildStorage(packageLocator: packageLocator, fileSystem: fileSystem)
                .existsValidCache(for: originHash)
        }
    }
}

/// Test trait that provides shared resolved packages.
private struct SharedResolvedPackagesTrait: TestTrait, TestScoping {
    func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: () async throws -> Void
    ) async throws {
        let temporaryDirectory = fileSystem.tempDirectory
            .appending(components: "PackageResolverCacheSystemTests", UUID().uuidString)
        let temporaryPackageURL = temporaryDirectory.appending(component: "TestingPackage")

        try fileSystem.createDirectory(temporaryDirectory, recursive: true)
        try fileSystem.copy(from: packageURL, to: temporaryPackageURL)

        defer {
            try? fileSystem.removeFileTree(temporaryDirectory)
        }

        let executor = ProcessExecutor()
        let manifestLoader = ManifestLoader(executor: executor)

        let rootManifest = try await manifestLoader.loadManifest(for: temporaryPackageURL)

        let packageLocation = PackageLocation(packageDirectory: temporaryPackageURL)
        let packageResolver: PackageResolver = await PackageResolver(
            packageLocator: packageLocation,
            rootManifest: rootManifest,
            cachePolicies: [],
            fileSystem: LocalFileSystem.default
        )
        let modulesGraph = try await packageResolver.resolve()

        let context = TestContext(
            resolvedPackages: Array(modulesGraph.allPackages.values),
            originHash: UUID().uuidString,
            packageLocation: packageLocation,
            localDiskCacheDirectory: temporaryDirectory.appending(component: "LocalDiskCache")
        )

        try await TestContext.$shared.withValue(context) {
            try await function()
        }
    }
}

fileprivate extension TestTrait where Self == SharedResolvedPackagesTrait {
    static var sharedResolvedPackagesTrait: Self { Self() }
}

/// In-memory implementation of resolved packages cache storage for testing.
private actor InMemoryCacheStorage: ResolvedPackagesCacheStorage {
    var caches: [String: [ScipioKitCore.ResolvedPackage]] = [:]
    private(set) var fetchCount = 0

    func existsValidCache(for originHash: String) async throws -> Bool {
        caches[originHash] != nil
    }

    func fetchResolvedPackages(for originHash: String) async throws -> [ScipioKitCore.ResolvedPackage] {
        fetchCount += 1
        guard let cache = caches[originHash] else {
            throw Error.noCache
        }
        return cache
    }

    func cacheResolvedPackages(_ resolvedPackages: [ScipioKitCore.ResolvedPackage], for originHash: String) async throws {
        caches[originHash] = resolvedPackages
    }

    enum Error: Swift.Error {
        case noCache
    }
}

private struct ValueCacheStorage: ResolvedPackagesCacheStorage {
    let storage: InMemoryCacheStorage

    func existsValidCache(for originHash: String) async throws -> Bool {
        try await storage.existsValidCache(for: originHash)
    }

    func fetchResolvedPackages(for originHash: String) async throws -> [ResolvedPackage] {
        try await storage.fetchResolvedPackages(for: originHash)
    }

    func cacheResolvedPackages(_ packages: [ResolvedPackage], for originHash: String) async throws {
        try await storage.cacheResolvedPackages(packages, for: originHash)
    }
}

private struct PackageLocation: PackageLocator {
    let packageDirectory: URL
}

private struct TestContext: Sendable {
    let resolvedPackages: [ResolvedPackage]
    let originHash: String?
    let packageLocation: PackageLocation
    let localDiskCacheDirectory: URL

    @TaskLocal static var shared: Self?
}
