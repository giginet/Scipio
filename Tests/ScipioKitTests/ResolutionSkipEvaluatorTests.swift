import Foundation
import PackageManifestKit
import Testing
@testable @_spi(Internals) import ScipioKit
@testable import ScipioKitCore

struct ResolutionSkipEvaluatorTests {
    private typealias Evaluator = PackageResolver.ResolutionSkipEvaluator

    private let fileSystem = LocalFileSystem.default

    @Test("Loads Package.resolved with an origin hash", .temporaryDirectory)
    func loadsPackageResolved() throws {
        let evaluator = try makeEvaluator()
        try writePackageResolved(#"{"originHash": "hash", "pins": [], "version": 3}"#)

        let packageResolved = try evaluator.loadPackageResolved()

        #expect(packageResolved.originHash == "hash")
    }

    @Test(
        "Rejects Package.resolved that cannot identify a cache",
        .temporaryDirectory,
        arguments: [
            (nil, .packageResolvedUnavailable),
            ("{", .packageResolvedUnavailable),
            (#"{"pins": [], "version": 2}"#, .originHashMissing),
        ] as [(String?, PackageResolver.ResolutionSkipEvaluator.Rejection)]
    )
    func rejectsUnusablePackageResolved(
        contents: String?,
        rejection: PackageResolver.ResolutionSkipEvaluator.Rejection
    ) throws {
        let evaluator = try makeEvaluator()
        if let contents {
            try writePackageResolved(contents)
        }

        #expect(throws: rejection) {
            try evaluator.loadPackageResolved()
        }
    }

    @Test("Finds the root package", .temporaryDirectory)
    func findsRootPackage() throws {
        let root = try ResolvedGraphFixtures.package(identity: "root", targets: [])
        let other = try ResolvedGraphFixtures.package(identity: "other", targets: [])

        let rootPackage = try makeEvaluator().findRootPackage(in: [other, root])

        #expect(rootPackage.id == root.id)
    }

    @Test("Accepts source control dependencies", .temporaryDirectory, arguments: [
        .remoteSourceControl("https://github.com/example/dependency.git"),
        .localSourceControl(URL(filePath: "/tmp/dependency")),
    ] as [PackageKind])
    func acceptsSourceControlDependency(kind: PackageKind) throws {
        let root = try ResolvedGraphFixtures.package(identity: "root", targets: [])
        let dependency = try makeDependency(kind: kind)

        #expect(throws: Never.self) {
            try makeEvaluator().rejectUnsupportedDependencies(of: root, in: [root, dependency])
        }
    }

    @Test("Rejects dependencies that need their contents", .temporaryDirectory, arguments: [
        (.fileSystem(URL(filePath: "/tmp/dependency")), .localPackage("dependency")),
        (.registry("example.dependency"), .registryPackage("dependency")),
    ] as [(PackageKind, PackageResolver.ResolutionSkipEvaluator.Rejection)])
    func rejectsUnsupportedDependency(
        kind: PackageKind,
        rejection: PackageResolver.ResolutionSkipEvaluator.Rejection
    ) throws {
        let evaluator = try makeEvaluator()
        let root = try ResolvedGraphFixtures.package(identity: "root", targets: [])
        let dependency = try makeDependency(kind: kind)

        #expect(throws: rejection) {
            try evaluator.rejectUnsupportedDependencies(of: root, in: [root, dependency])
        }
    }

    @Test("Rejects a cache without the current root package", .temporaryDirectory)
    func rejectsMissingRootPackage() throws {
        let evaluator = try makeEvaluator()
        let other = try ResolvedGraphFixtures.package(identity: "other", targets: [])

        #expect(throws: Evaluator.Rejection.snapshotUnavailable) {
            try evaluator.findRootPackage(in: [other])
        }
    }

    private func makeEvaluator() throws -> Evaluator {
        try Evaluator(
            packageDirectory: TemporaryDirectory.url,
            rootManifest: ResolvedGraphFixtures.manifest(identity: "root"),
            resolveExecutor: .init(fileSystem: fileSystem, executor: ProcessExecutor())
        )
    }

    private func writePackageResolved(_ contents: String) throws {
        try fileSystem.writeFileContents(TemporaryDirectory.url.appending(component: "Package.resolved"), string: contents)
    }

    private func makeDependency(kind: PackageKind) throws -> ResolvedPackage {
        var package = try ResolvedGraphFixtures.package(identity: "dependency", targets: [])
        package.resolvedPackageKind = kind
        return package
    }
}
