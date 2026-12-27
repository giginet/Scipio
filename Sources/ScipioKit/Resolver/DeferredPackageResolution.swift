import Foundation
import ScipioKitCore

/// Whether `swift package resolve` has already run for a package graph.
enum PackageResolutionState: Sendable {
    /// Checkouts and binary artifacts are available.
    case completed
    /// Packages must be resolved before their contents are accessed.
    case deferred(DeferredPackageResolution)
}

/// Runs the skipped `swift package resolve` at most once.
actor DeferredPackageResolution {
    enum Error: LocalizedError {
        case pinsChanged

        var errorDescription: String? {
            switch self {
            case .pinsChanged:
                "Resolving packages changed Package.resolved, so the cached resolution is outdated. Please run the command again."
            }
        }
    }

    private let packageDirectory: URL
    private let expectedPins: Set<Pin>
    private let resolveExecutor: PackageResolver.PackageResolveExecutor
    private var task: Task<Void, any Swift.Error>?

    init(
        packageDirectory: URL,
        expectedPins: [Pin],
        resolveExecutor: PackageResolver.PackageResolveExecutor
    ) {
        self.packageDirectory = packageDirectory
        self.expectedPins = Set(expectedPins)
        self.resolveExecutor = resolveExecutor
    }

    func ensureResolved() async throws {
        if let task {
            return try await task.value
        }

        let task = Task { [packageDirectory, expectedPins, resolveExecutor] in
            logger.info("🔁 Some artifacts are not cached. Resolving Dependencies...")
            let packageResolved = try await resolveExecutor.execute(packageDirectory: packageDirectory)
            guard Set(packageResolved?.pins ?? []) == expectedPins else {
                throw Error.pinsChanged
            }
        }
        // Store the task before awaiting it so that concurrent callers share one resolution.
        self.task = task
        try await task.value
    }
}
