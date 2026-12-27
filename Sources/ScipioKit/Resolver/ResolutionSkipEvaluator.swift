import Foundation
import PackageManifestKit
import ScipioKitCore

extension PackageResolver {
    /// Decides whether a cached resolution can be used without running `swift package resolve`.
    struct ResolutionSkipEvaluator {
        enum Rejection: Error, Equatable, CustomStringConvertible {
            case packageResolvedUnavailable
            case originHashMissing
            case snapshotUnavailable
            case localPackage(String)
            case registryPackage(String)

            var description: String {
                switch self {
                case .packageResolvedUnavailable:
                    "Package.resolved is missing or unreadable"
                case .originHashMissing:
                    """
                    Package.resolved has no originHash. \
                    Use swift-tools-version 6.0 or later, and then delete and regenerate Package.resolved
                    """
                case .snapshotUnavailable:
                    "no valid resolved packages cache is available"
                case .localPackage(let identity):
                    "changes in the local package \(identity) cannot be detected"
                case .registryPackage(let identity):
                    "the registry package \(identity) is not supported"
                }
            }
        }

        let packageDirectory: URL
        let rootManifest: Manifest
        let resolveExecutor: PackageResolveExecutor

        /// Loads Package.resolved, whose origin hash identifies the resolved packages cache.
        func loadPackageResolved() throws -> PackageResolved {
            guard let packageResolved = try? resolveExecutor.loadPackageResolved(packageDirectory: packageDirectory) else {
                throw Rejection.packageResolvedUnavailable
            }
            guard packageResolved.originHash != nil else {
                throw Rejection.originHashMissing
            }
            return packageResolved
        }

        /// Finds the root package cached for the current root manifest.
        func findRootPackage(in packages: some Collection<ResolvedPackage>) throws -> ResolvedPackage {
            guard let rootPackage = packages.first(where: { $0.manifest == rootManifest }) else {
                throw Rejection.snapshotUnavailable
            }
            return rootPackage
        }

        /// Rejects dependencies that cannot be used without resolving packages.
        func rejectUnsupportedDependencies(
            of rootPackage: ResolvedPackage,
            in packages: some Collection<ResolvedPackage>
        ) throws {
            for package in packages where package.id != rootPackage.id {
                switch package.resolvedPackageKind {
                case .root, .fileSystem:
                    throw Rejection.localPackage(package.id.packageIdentity)
                case .registry:
                    // The cache key needs the metadata file inside the downloaded package.
                    throw Rejection.registryPackage(package.id.packageIdentity)
                case .localSourceControl, .remoteSourceControl:
                    continue
                }
            }
        }
    }
}
