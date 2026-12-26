import Foundation

/// Encodes resolved packages into the data to store in a `ResolvedPackagesCacheStorage`.
///
/// Custom storages should use this instead of encoding `[ResolvedPackage]` directly.
/// Direct encoding duplicates shared dependencies, so its size can grow exponentially with the depth of the graph.
public struct ResolvedPackagesEncoder: Sendable {
    private let jsonEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        // Sorted keys give identical bytes for identical input.
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    public init() {}

    /// Encodes resolved packages, storing each package, module, and product only once.
    public func encode(_ resolvedPackages: [ResolvedPackage]) throws -> Data {
        try jsonEncoder.encode(ResolvedPackagesSnapshot(resolvedPackages: resolvedPackages))
    }
}

/// Decodes resolved packages from the data created by `ResolvedPackagesEncoder`.
public struct ResolvedPackagesDecoder: Sendable {
    private let jsonDecoder = JSONDecoder()

    public init() {}

    /// Restores resolved packages.
    ///
    /// - Throws: An error if the data is corrupted or was written in an unsupported format version.
    ///   Storages should treat it as a cache miss.
    public func decode(_ data: Data) throws -> [ResolvedPackage] {
        try jsonDecoder.decode(ResolvedPackagesSnapshot.self, from: data).restoreResolvedPackages()
    }
}
