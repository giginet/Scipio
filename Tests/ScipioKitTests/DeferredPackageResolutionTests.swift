import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit
@testable import ScipioKitCore

struct DeferredPackageResolutionTests {
    private let executor = StubbableExecutor { StubbableExecutorResult(arguments: $0, success: "") }

    @Test("Concurrent callers share one resolution", .temporaryDirectory)
    func resolvesOnce() async throws {
        let resolution = try makeResolution(resolvedRevision: "expected")

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask { try await resolution.ensureResolved() }
            }
            try await group.waitForAll()
        }

        #expect(await executor.calledCount == 1)
    }

    @Test("Fails if the resolution changes pins", .temporaryDirectory)
    func rejectsChangedPins() async throws {
        let resolution = try makeResolution(resolvedRevision: "changed")

        await #expect(throws: DeferredPackageResolution.Error.pinsChanged) {
            try await resolution.ensureResolved()
        }
    }

    private func makeResolution(resolvedRevision: String) throws -> DeferredPackageResolution {
        let fileSystem = LocalFileSystem.default
        let directory = TemporaryDirectory.url
        let expected = try JSONDecoder().decode(PackageResolved.self, from: packageResolved(revision: "expected"))
        try fileSystem.writeFileContents(
            directory.appending(component: "Package.resolved"),
            data: packageResolved(revision: resolvedRevision)
        )
        return DeferredPackageResolution(
            packageDirectory: directory,
            expectedPins: expected.pins,
            resolveExecutor: .init(fileSystem: fileSystem, executor: executor)
        )
    }

    private func packageResolved(revision: String) -> Data {
        Data("""
        {
          "pins": [{
            "identity": "library",
            "kind": "remoteSourceControl",
            "location": "https://github.com/example/library.git",
            "state": {"revision": "\(revision)", "version": "1.0.0"}
          }],
          "version": 3
        }
        """.utf8)
    }
}
