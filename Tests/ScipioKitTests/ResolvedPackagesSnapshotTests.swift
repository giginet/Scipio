import Foundation
import PackageManifestKit
import Testing
@testable import ScipioKit
@testable import ScipioKitCore

struct ResolvedPackagesSnapshotTests {
    private let jsonEncoder = ResolvedGraphFixtures.makeCanonicalJSONEncoder()
    private let jsonDecoder = JSONDecoder()

    private static let formatFixtureURL = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(components: "Resources", "Fixtures", "ResolvedPackagesSnapshotTests", "ResolvedPackagesSnapshot_v3.json")

    // MARK: Round trip

    @Test("Build tool plugin products and their tools round-trip separately from runtime dependencies")
    func roundTripPreservesPluginDependencies() throws {
        let tool = try ResolvedGraphFixtures.resolvedModule(name: "Generator", targetType: "executable")
        let plugin = try ResolvedGraphFixtures.resolvedModule(
            name: "BuildPlugin", targetType: "plugin", dependencies: [.module(tool, conditions: [])]
        )
        let product = try ResolvedGraphFixtures.resolvedProduct(name: "GenerateSources", modules: [plugin])
        let macro = try ResolvedGraphFixtures.resolvedModule(
            name: "Macro", targetType: "macro", pluginDependencies: [.product(product, conditions: []), .module(plugin, conditions: [])]
        )
        let package = try ResolvedGraphFixtures.package(targets: [macro], products: [product])
        var snapshot = ResolvedPackagesSnapshot(resolvedPackages: [package])
        let encoded = try jsonEncoder.encode(snapshot)

        let restored = try jsonDecoder.decode(ResolvedPackagesSnapshot.self, from: encoded).restoreResolvedPackages()
        let restoredMacro = try #require(restored.first?.targets.first)
        #expect(restoredMacro.dependencies.isEmpty)
        #expect(restoredMacro.pluginDependencies.count == 2)
        let restoredPlugin = try #require(restoredMacro.pluginDependencies.first?.product?.modules.first)
        #expect(restoredPlugin.dependencies.first?.module?.name == "Generator")
        #expect(try jsonEncoder.encode(ResolvedPackagesSnapshot(resolvedPackages: restored)) == encoded)

        let macroIndex = try #require(snapshot.modules.firstIndex { $0.underlying.name == "Macro" })
        snapshot.modules[macroIndex].pluginDependencies = [.init(kind: .module, index: macroIndex, conditions: [])]
        #expect(throws: ResolvedPackagesSnapshot.RestoreError.dependencyCycleDetected) {
            try snapshot.restoreResolvedPackages()
        }
        snapshot.modules[macroIndex].pluginDependencies = [.init(kind: .product, index: 99, conditions: [])]
        #expect(throws: ResolvedPackagesSnapshot.RestoreError.invalidProductReference(index: 99)) {
            try snapshot.restoreResolvedPackages()
        }
    }

    @Test("Snapshots written before plugin dependency resolution are rejected")
    func rejectsSnapshotWithoutPluginDependencies() throws {
        let legacy = Self.formatFixtureURL.deletingLastPathComponent().appending(component: "ResolvedPackagesSnapshot_v2.json")
        #expect(throws: DecodingError.self) {
            try jsonDecoder.decode(ResolvedPackagesSnapshot.self, from: Data(contentsOf: legacy))
        }
    }

    @Test("A resolved graph round-trips through encoding and restoring")
    func roundTripPreservesGraph() throws {
        let original = [try ResolvedGraphFixtures.diamondChainPackage(depth: 12)]

        let data = try jsonEncoder.encode(ResolvedPackagesSnapshot(resolvedPackages: original))
        let restored = try jsonDecoder.decode(ResolvedPackagesSnapshot.self, from: data).restoreResolvedPackages()

        // `==` compares modules and products by identity; the canonical-bytes
        // comparison and the value-level spot checks cover the deep structure.
        #expect(restored == original)
        #expect(try jsonEncoder.encode(ResolvedPackagesSnapshot(resolvedPackages: restored)) == data)

        let restoredPackage = try #require(restored.first)
        let originalPackage = try #require(original.first)
        #expect(restoredPackage.manifest == originalPackage.manifest)
        #expect(restoredPackage.pinState == originalPackage.pinState)

        let restoredRoot = try #require(restoredPackage.targets.last)
        let originalRoot = try #require(originalPackage.targets.last)
        #expect(restoredRoot.underlying == originalRoot.underlying)
        // Edge kinds, order, and conditions, compared by value.
        #expect(restoredRoot.dependencies == originalRoot.dependencies)
    }

    @Test("A registry pin round-trips through the snapshot")
    func roundTripPreservesRegistryPin() throws {
        var package = try ResolvedGraphFixtures.package(
            identity: "example.library", targets: [],
            pinState: .registry(identity: "example.library", version: "1.2.3")
        )
        package.resolvedPackageKind = .registry("example.library")
        let data = try jsonEncoder.encode(ResolvedPackagesSnapshot(resolvedPackages: [package]))
        let restored = try jsonDecoder.decode(ResolvedPackagesSnapshot.self, from: data).restoreResolvedPackages()
        let restoredPackage = try #require(restored.first)
        #expect(restoredPackage.pinState == package.pinState)
        #expect(restoredPackage.resolvedPackageKind == package.resolvedPackageKind)
    }

    @Test("A system-library module type round-trips through the snapshot")
    func roundTripPreservesSystemModuleType() throws {
        let moduleDirectory = URL(filePath: "/tmp/example-package/Sources/SysShim")
        let systemModuleType = ResolvedModuleType.system(
            includeDir: moduleDirectory,
            publicHeaders: [moduleDirectory.appending(component: "shim.h")],
            moduleMapPath: moduleDirectory.appending(component: "module.modulemap")
        )
        let systemModule = try ResolvedGraphFixtures.resolvedModule(
            name: "SysShim",
            targetType: "system",
            resolvedModuleType: systemModuleType
        )
        let original = [try ResolvedGraphFixtures.package(targets: [systemModule])]

        let data = try jsonEncoder.encode(ResolvedPackagesSnapshot(resolvedPackages: original))
        let restored = try jsonDecoder.decode(ResolvedPackagesSnapshot.self, from: data).restoreResolvedPackages()

        let restoredModule = try #require(restored.first?.targets.first)
        #expect(restoredModule.resolvedModuleType == systemModuleType)
        // A restored system module must pass the staleness gate that guards cache reuse.
        #expect(!PackageResolver.containsStaleSystemModule(in: [restoredModule]))
    }

    @Test("Restoring produces one value per identity")
    func restoreProducesOneValuePerIdentity() throws {
        let original = [try ResolvedGraphFixtures.diamondChainPackage(depth: 12)]
        let snapshot = ResolvedPackagesSnapshot(resolvedPackages: original)

        let restored = try snapshot.restoreResolvedPackages()

        // The same collection `PackageResolver.restoreCache` performs.
        let allModules = Set(
            try restored.flatMap(\.targets).flatMap { target in
                [target] + (try target.recursiveModuleDependencies())
            }
        )
        #expect(allModules.count == snapshot.modules.count)
    }

    // A regression to tree expansion would make the deep encoding ~2^10 times
    // larger instead of ~2 times.
    @Test("The encoded size grows linearly with the graph depth", .timeLimit(.minutes(1)))
    func encodedSizeGrowsLinearly() throws {
        let shallow = try encodedSize(depth: 10)
        let deep = try encodedSize(depth: 20)

        #expect(deep < shallow * 3)
        #expect(deep < 200_000)
    }

    // MARK: Format stability

    /// Pins the encoded JSON of version 3 with a fixture so an unversioned format change fails here.
    /// On mismatch, writes the current output as `.actual`; to adopt it,
    /// bump the version and replace the fixture with that file.
    @Test("The stored format matches the checked-in version 3 fixture")
    func formatVersion3MatchesFixture() throws {
        let original = [try ResolvedGraphFixtures.diamondChainPackage(depth: 3)]
        let encoded = try jsonEncoder.encode(ResolvedPackagesSnapshot(resolvedPackages: original))

        let fixtureData = try Data(contentsOf: Self.formatFixtureURL)
        if encoded != fixtureData {
            try encoded.write(to: Self.formatFixtureURL.appendingPathExtension("actual"))
        }
        #expect(
            encoded == fixtureData,
            "The stored format changed: bump `currentFormatVersion` and adopt the recorded .actual file as the new fixture."
        )

        // Files written in the version 3 format must keep restoring for as
        // long as `currentFormatVersion` stays 3.
        let restored = try jsonDecoder.decode(ResolvedPackagesSnapshot.self, from: fixtureData).restoreResolvedPackages()
        #expect(restored == original)
    }

    @Test("A snapshot whose pin state has no kind fails to decode as a missing key")
    func rejectsPinStateWithoutKind() throws {
        let fixture = try String(contentsOf: Self.formatFixtureURL, encoding: .utf8)
        let withoutKind = fixture.replacingOccurrences(of: #""kind":"sourceControl","#, with: "")
        #expect(withoutKind != fixture)

        #expect {
            try jsonDecoder.decode(ResolvedPackagesSnapshot.self, from: Data(withoutKind.utf8))
        } throws: { error in
            guard case .keyNotFound(let key, _) = error as? DecodingError else {
                return false
            }
            return key.stringValue == "kind"
        }
    }

    // MARK: Validation of untrusted snapshots

    @Test("Restoring rejects an unsupported format version", arguments: [1, 2, 99])
    func rejectsUnsupportedFormatVersion(version: Int) throws {
        var snapshot = try makeSnapshot()
        snapshot.formatVersion = version

        #expect(throws: ResolvedPackagesSnapshot.RestoreError.unsupportedFormatVersion(found: version, supported: 3)) {
            try snapshot.restoreResolvedPackages()
        }
    }

    /// A way to corrupt an otherwise valid snapshot; restoring must reject
    /// every case with the matching `RestoreError`.
    enum Tampering: CaseIterable {
        case moduleReferenceInModuleDependencies
        case productReferenceInModuleDependencies
        case moduleReferenceInProductModules
        case moduleReferenceInPackageTargets
        case productReferenceInPackageProducts
        case duplicatedModuleIdentity
        case duplicatedProductIdentity
        case duplicatedPackageIdentity
    }

    @Test("Restoring rejects a tampered snapshot", arguments: Tampering.allCases)
    func rejectsTamperedSnapshot(_ tampering: Tampering) throws {
        var snapshot = try makeSnapshot()
        let expectedError: ResolvedPackagesSnapshot.RestoreError

        switch tampering {
        case .moduleReferenceInModuleDependencies:
            let edge = try #require(edgeIndex(in: snapshot, kind: .module))
            snapshot.modules[edge.module].dependencies[edge.dependency].index = 9_999
            expectedError = .invalidModuleReference(index: 9_999)
        case .productReferenceInModuleDependencies:
            let edge = try #require(edgeIndex(in: snapshot, kind: .product))
            snapshot.modules[edge.module].dependencies[edge.dependency].index = 9_999
            expectedError = .invalidProductReference(index: 9_999)
        case .moduleReferenceInProductModules:
            snapshot.products[0].moduleIndices = [9_999]
            expectedError = .invalidModuleReference(index: 9_999)
        case .moduleReferenceInPackageTargets:
            snapshot.packages[0].targetIndices = [9_999]
            expectedError = .invalidModuleReference(index: 9_999)
        case .productReferenceInPackageProducts:
            snapshot.packages[0].productIndices = [9_999]
            expectedError = .invalidProductReference(index: 9_999)
        case .duplicatedModuleIdentity:
            snapshot.modules.append(snapshot.modules[0])
            expectedError = .duplicateModuleIdentity(snapshot.modules[0].identity)
        case .duplicatedProductIdentity:
            snapshot.products.append(snapshot.products[0])
            expectedError = .duplicateProductIdentity(snapshot.products[0].identity)
        case .duplicatedPackageIdentity:
            snapshot.packages.append(snapshot.packages[0])
            expectedError = .duplicatePackageIdentity(snapshot.packages[0].packageIdentity)
        }

        #expect(throws: expectedError) {
            try snapshot.restoreResolvedPackages()
        }
    }

    @Test("Restoring rejects a dependency cycle instead of hanging")
    func rejectsDependencyCycle() throws {
        var snapshot = try makeSnapshot(depth: 2)
        // Close a cycle by making the leaf depend back on its dependent.
        let dependentIndex = try #require(snapshot.modules.firstIndex { !$0.dependencies.isEmpty })
        let leafIndex = try #require(snapshot.modules.firstIndex { $0.dependencies.isEmpty })
        snapshot.modules[leafIndex].dependencies = [
            .init(kind: .module, index: dependentIndex, conditions: []),
        ]

        #expect(throws: ResolvedPackagesSnapshot.RestoreError.dependencyCycleDetected) {
            try snapshot.restoreResolvedPackages()
        }
    }

    @Test("Dependency depth is capped at the supported maximum")
    func enforcesDependencyDepthLimit() throws {
        let maxDepth = ResolvedPackagesSnapshot.maxDependencyDepth

        // At the limit, restoring and re-flattening (the cross-storage sharing
        // path) must both stay iterative; recursion would overflow the stack.
        let restored = try makeChainSnapshot(depth: maxDepth).restoreResolvedPackages()
        #expect(restored.first?.targets.first?.underlying.name == "Module0")
        #expect(ResolvedPackagesSnapshot(resolvedPackages: restored).modules.count == maxDepth)

        #expect(throws: ResolvedPackagesSnapshot.RestoreError.dependencyChainTooDeep(depth: maxDepth + 1)) {
            try makeChainSnapshot(depth: maxDepth + 1).restoreResolvedPackages()
        }
    }

    // MARK: Helpers

    private func makeSnapshot(depth: Int = 4) throws -> ResolvedPackagesSnapshot {
        ResolvedPackagesSnapshot(resolvedPackages: [try ResolvedGraphFixtures.diamondChainPackage(depth: depth)])
    }

    /// The position of the first dependency edge of the given kind.
    private func edgeIndex(
        in snapshot: ResolvedPackagesSnapshot,
        kind: ResolvedPackagesSnapshot.DependencyRecord.Kind
    ) -> (module: Int, dependency: Int)? {
        for (moduleIndex, module) in snapshot.modules.enumerated() {
            if let dependencyIndex = module.dependencies.firstIndex(where: { $0.kind == kind }) {
                return (moduleIndex, dependencyIndex)
            }
        }
        return nil
    }

    private func encodedSize(depth: Int) throws -> Int {
        let packages = [try ResolvedGraphFixtures.diamondChainPackage(depth: depth)]
        return try jsonEncoder.encode(ResolvedPackagesSnapshot(resolvedPackages: packages)).count
    }

    /// A snapshot of one package whose first target heads a linear dependency
    /// chain, built from records directly so that arbitrary depths don't
    /// require building the equally deep value graph first.
    private func makeChainSnapshot(depth: Int) throws -> ResolvedPackagesSnapshot {
        let packageID = ResolvedGraphFixtures.packageID()

        var snapshot = ResolvedPackagesSnapshot(resolvedPackages: [])
        snapshot.modules = try (0..<depth).map { index in
            ResolvedPackagesSnapshot.ModuleRecord(
                underlying: try ResolvedGraphFixtures.target(name: "Module\(index)"),
                dependencies: index + 1 < depth ? [.init(kind: .module, index: index + 1, conditions: [])] : [],
                pluginDependencies: [],
                localPackageURL: URL(filePath: "/tmp/example-package"),
                packageID: packageID,
                resolvedModuleType: .swift
            )
        }
        snapshot.packages = [
            ResolvedPackagesSnapshot.PackageRecord(
                packageIdentity: packageID.packageIdentity,
                manifest: try ResolvedGraphFixtures.manifest(identity: packageID.packageIdentity),
                resolvedPackageKind: .remoteSourceControl(ResolvedGraphFixtures.packageURLString(packageID.packageIdentity)),
                path: "/tmp/example-package",
                pinState: nil,
                targetIndices: [0],
                productIndices: []
            ),
        ]
        return snapshot
    }
}
