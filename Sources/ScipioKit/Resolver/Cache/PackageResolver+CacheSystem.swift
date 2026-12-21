import Foundation
import AsyncOperations
import CryptoKit
import ScipioKitCore
import CacheStorage

extension PackageResolver {
    /// Manages caching and restoration of resolved packages across multiple storage backends.
    struct CacheSystem {
        static let defaultParallelNumber: UInt = 4
        private let fileSystem: any FileSystem
        private let packageLocator: any PackageLocator
        private let cachePolicies: [Runner.Options.ResolvedPackagesCachePolicy]

        init(
            fileSystem: some FileSystem,
            packageLocator: some PackageLocator,
            cachePolicies: [Runner.Options.ResolvedPackagesCachePolicy]
        ) {
            self.fileSystem = fileSystem
            self.packageLocator =  packageLocator
            self.cachePolicies = cachePolicies
        }

        static func cacheKey(for packageResolved: PackageResolved?) -> String? {
            guard let packageResolved, let originHash = packageResolved.originHash else { return nil }

            struct KeyInput: Encodable {
                let originHash: String
                let pins: [Pin]
            }

            let input = KeyInput(
                originHash: originHash,
                pins: packageResolved.pins.sorted { $0.identity < $1.identity }
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(input) else { return nil }

            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return "v2-\(digest)"
        }

        /// Stores resolved packages to configured cache storages.
        func cacheResolvedPackages(
            _ resolvedPackages: [ResolvedPackage],
            for cacheKey: String
        ) async {
            let storages = cachePolicies.storages(for: .producer, packageLocator: packageLocator, fileSystem: fileSystem)
            guard !storages.isEmpty else { return }

            await storages.asyncForEach(numberOfConcurrentTasks: Self.defaultParallelNumber) { storage, _ in
                logger.info("🚀 Cache resolved packages to cache storage: \(storage.displayName)")
                await self.cacheResolvedPackages(resolvedPackages, for: cacheKey, to: storage)
            }
        }

        /// Attempts to restore resolved packages from cache storages.
        func restoreCacheIfPossible<Restored: Sendable>(
            for cacheKey: String,
            validating validate: @Sendable ([ResolvedPackage]) -> Restored?
        ) async -> RestoreResult<Restored> {
            let storages = cachePolicies.storages(for: .consumer, packageLocator: packageLocator, fileSystem: fileSystem)
            guard !storages.isEmpty else {
                return .noCache
            }

            logger.info(
                "▶️ Starting restoration of resolved packages from \(storages.count) cache storage(s)",
                metadata: .color(.green)
            )

            var errors: [any Error] = []
            var rejectedStorageIndices: Set<Int> = []

            for (index, entry) in storages.enumerated() {
                let storage = entry.storage
                let storageName = storage.displayName
                let logSuffix = "[\(index)] \(storageName)"

                do {
                    guard try await storage.existsValidCache(for: cacheKey) else {
                        logger.info("ℹ️ Cache not found for resolved packages (\(cacheKey)) from cache storage.", metadata: .color(.green))
                        continue
                    }

                    let packages = try await storage.fetchResolvedPackages(for: cacheKey)
                    guard !packages.isEmpty, let restored = validate(packages) else {
                        rejectedStorageIndices.insert(index)
                        continue
                    }

                    logger.info(
                        "✅ Restored resolved packages from cache storage: \(logSuffix)",
                        metadata: .color(.green)
                    )
                    await shareResolvedPackages(
                        packages, for: cacheKey, to: storages,
                        excluding: storage, replacing: rejectedStorageIndices
                    )
                    return .restored(restored)
                } catch {
                    logger.warning(
                        "⚠️ Restoring resolved packages from cache storage: \(logSuffix) failed",
                        metadata: .color(.yellow)
                    )
                    errors.append(error)
                    continue
                }
            }

            logger.info("⏹️ Restoration of resolved packages finished", metadata: .color(.green))

            if errors.isEmpty {
                return .noCache
            } else {
                return .failed(CombinedErrors(errors: errors))
            }
        }

        /// Shares resolved packages to writable storages with missing or rejected caches.
        private func shareResolvedPackages(
            _ resolvedPackages: [ResolvedPackage],
            for cacheKey: String,
            to storages: [(storage: any ResolvedPackagesCacheStorage, isProducer: Bool)],
            excluding source: any ResolvedPackagesCacheStorage,
            replacing rejectedStorageIndices: Set<Int>
        ) async {
            await storages.enumerated().asyncForEach(numberOfConcurrentTasks: Self.defaultParallelNumber) { index, entry in
                let storage = entry.storage
                guard entry.isProducer, !areStoragesEqual(storage, source) else { return }
                do {
                    if !rejectedStorageIndices.contains(index), try await storage.existsValidCache(for: cacheKey) {
                        return
                    }
                    logger.info("🔄 Sharing resolved packages to \(storage.displayName)")
                    await self.cacheResolvedPackages(resolvedPackages, for: cacheKey, to: storage)
                } catch {
                    logger.warning("⚠️ Failed to share resolved packages to \(storage.displayName): \(error)", metadata: .color(.yellow))
                }
            }
        }

        /// Stores resolved packages to a specific cache storage.
        private func cacheResolvedPackages(
            _ resolvedPackages: [ResolvedPackage],
            for cacheKey: String,
            to storage: some ResolvedPackagesCacheStorage
        ) async {
            do {
                try await storage.cacheResolvedPackages(resolvedPackages, for: cacheKey)
            } catch {
                logger.warning("⚠️ Can't create resolved package caches for \(cacheKey) to cache storage: \(storage.displayName)")
                logger.error(error)
            }
        }

        private func areStoragesEqual(_ lhs: any ResolvedPackagesCacheStorage, _ rhs: any ResolvedPackagesCacheStorage) -> Bool {
            // For LocalDiskCacheStorage (value type), use Equatable comparison
            if let lhsLocal = lhs as? LocalDiskCacheStorage,
               let rhsLocal = rhs as? LocalDiskCacheStorage {
                return lhsLocal == rhsLocal
            }

            // For reference types (actors, classes), use ObjectIdentifier comparison
            return ObjectIdentifier(lhs as AnyObject) == ObjectIdentifier(rhs as AnyObject)
        }

        struct CombinedErrors: LocalizedError {
            var errors: [any Error]

            init(errors: [any Error]) {
                self.errors = errors
            }

            var errorDescription: String? {
                errors.compactMap(\.localizedDescription).joined(separator: "\n\n")
            }
        }

        enum RestoreResult<Restored: Sendable>: Sendable {
            case noCache
            case restored(Restored)
            case failed(LocalizedError?)
        }
    }
}

extension [Runner.Options.ResolvedPackagesCachePolicy] {
    /// Builds cache storages filtered by the specified actor kind.
    fileprivate func storages(
        for actor: Runner.Options.CacheActorKind,
        packageLocator: some PackageLocator,
        fileSystem: some FileSystem
    ) -> [(storage: any ResolvedPackagesCacheStorage, isProducer: Bool)] {
        reduce(into: []) { result, cachePolicy in
            if cachePolicy.actors.contains(actor) {
                let storage = cachePolicy.storage.buildStorage(packageLocator: packageLocator, fileSystem: fileSystem)
                result.append((storage, cachePolicy.actors.contains(.producer)))
            }
        }
    }
}
