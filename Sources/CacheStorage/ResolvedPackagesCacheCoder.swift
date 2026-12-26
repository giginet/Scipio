import Foundation

/// Converts resolved packages to and from the data to store in a `ResolvedPackagesCacheStorage`.
///
/// Custom storages should use this instead of encoding `[ResolvedPackage]` directly.
/// Direct encoding duplicates shared dependencies, so its size can grow exponentially with the depth of the graph.
public enum ResolvedPackagesCacheCoder {
    /// Encodes resolved packages, storing each package, module, and product only once.
    public static func encode(_ resolvedPackages: [ResolvedPackage]) throws -> Data {
        let encoder = JSONEncoder()
        // Sorted keys give identical bytes for identical input.
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(ResolvedPackagesSnapshot(resolvedPackages: resolvedPackages))
    }

    /// Restores resolved packages from data created by `encode(_:)`.
    ///
    /// - Throws: An error if the data is corrupted or was written in an unsupported format version.
    ///   Storages should treat it as a cache miss.
    public static func decode(_ data: Data) throws -> [ResolvedPackage] {
        try JSONDecoder().decode(ResolvedPackagesSnapshot.self, from: data).restoreResolvedPackages()
    }
}
