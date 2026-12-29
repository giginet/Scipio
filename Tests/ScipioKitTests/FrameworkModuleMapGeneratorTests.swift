import Foundation
@testable import ScipioKit
@testable import ScipioKitCore
import Testing

private let fixturesPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Resources")
    .appendingPathComponent("Fixtures")
private let clangPackageWithUmbrellaDirectoryPath = fixturesPath.appendingPathComponent("ClangPackageWithUmbrellaDirectory")
private let clangPackageWithRelativePublicHeadersPath = fixturesPath.appendingPathComponent("ClangPackageWithRelativePublicHeadersPath")
private let packageWithSystemLibraryTargetPath = fixturesPath.appendingPathComponent("PackageWithSystemLibraryTarget")

private struct PackageLocatorMock: PackageLocator {
    let packageDirectory: URL
}

@Suite(.serialized)
struct FrameworkModuleMapGeneratorTests {
    let fileSystem: LocalFileSystem = .default
    let temporaryDirectory: URL

    init() {
        self.temporaryDirectory = fileSystem
            .tempDirectory
            .appending(components: "FrameworkModuleMapGeneratorTests")
    }

    @Test
    func generate_keepPublicHeadersStructure_is_false() async throws {
        let outputDirectory = temporaryDirectory.appending(component: #function)
        defer { try? fileSystem.removeFileTree(outputDirectory) }

        let generatedModuleMapContents = try await generateModuleMap(
            for: clangPackageWithUmbrellaDirectoryPath,
            moduleName: "MyTarget",
            keepPublicHeadersStructure: false,
            outputDirectory: outputDirectory
        )
        let expectedModuleMapContents = """
framework module MyTarget {
    header "a.h"
    header "add.h"
    header "b.h"
    header "c.h"
    header "my_target.h"
    export *
}
"""
        #expect(generatedModuleMapContents == expectedModuleMapContents)
    }

    @Test
    func generate_keepPublicHeadersStructure_is_true() async throws {
        let outputDirectory = temporaryDirectory.appending(component: #function)
        defer { try? fileSystem.removeFileTree(outputDirectory) }

        let generatedModuleMapContents = try await generateModuleMap(
            for: clangPackageWithUmbrellaDirectoryPath,
            moduleName: "MyTarget",
            keepPublicHeadersStructure: true,
            outputDirectory: outputDirectory
        )
        let expectedModuleMapContents = """
framework module MyTarget {
    header "a.h"
    header "add.h"
    header "b.h"
    header "my_target.h"
    header "subdir/c.h"
    export *
}
"""
        #expect(generatedModuleMapContents == expectedModuleMapContents)
    }

    @Test
    func generate_keepPublicHeadersStructure_is_true_withRelativePublicHeadersPath() async throws {
        let outputDirectory = temporaryDirectory.appending(component: #function)
        defer { try? fileSystem.removeFileTree(outputDirectory) }

        let generatedModuleMapContents = try await generateModuleMap(
            for: clangPackageWithRelativePublicHeadersPath,
            moduleName: "ClangPackageWithRelativePublicHeadersPath",
            keepPublicHeadersStructure: true,
            outputDirectory: outputDirectory
        )
        let expectedModuleMapContents = """
framework module ClangPackageWithRelativePublicHeadersPath {
    header "ClangPackageWithRelativePublicHeadersPath/add.h"
    export *
}
"""
        #expect(generatedModuleMapContents == expectedModuleMapContents)
    }

    @Test
    func generate_systemLibraryTarget() async throws {
        let outputDirectory = temporaryDirectory.appending(component: #function)
        defer { try? fileSystem.removeFileTree(outputDirectory) }

        let generatedModuleMapContents = try await generateModuleMap(
            for: packageWithSystemLibraryTargetPath,
            moduleName: "SysShim",
            keepPublicHeadersStructure: true,
            outputDirectory: outputDirectory
        )
        // The shipped module map is converted to a framework module; the declaration is found
        // even below leading comment lines, which stay in place.
        let expectedModuleMapContents = """
// A leading comment: the framework conversion must still find the declaration below.
framework module SysShim {
    header "shim.h"
    export *
}
"""
        #expect(generatedModuleMapContents == expectedModuleMapContents)
    }

    @Test
    func generate_skipsNonFrameworkDependenciesInLinkSection() async throws {
        let outputDirectory = temporaryDirectory.appending(component: #function)
        defer { try? fileSystem.removeFileTree(outputDirectory) }

        let executable = try ResolvedGraphFixtures.resolvedModule(
            name: "HelperTool",
            targetType: "executable"
        )
        let library = try ResolvedGraphFixtures.resolvedModule(name: "RealLib")
        let target = try ResolvedGraphFixtures.resolvedModule(
            name: "MyTarget",
            dependencies: [
                .module(executable, conditions: []),
                .module(library, conditions: []),
            ]
        )

        let generatedModuleMapContents = try await generateModuleMap(
            for: clangPackageWithUmbrellaDirectoryPath,
            moduleName: "MyTarget",
            keepPublicHeadersStructure: false,
            outputDirectory: outputDirectory,
            resolvedTarget: target
        )

        #expect(generatedModuleMapContents.contains("link framework \"RealLib\""))
        #expect(!generatedModuleMapContents.contains("link framework \"HelperTool\""))
    }

    @Test(.temporaryDirectory, arguments: [
        (SDK.macOS, "MacFramework"),
        (.macCatalyst, "CatalystFramework"),
        (.iOS, "DeviceFramework"),
        (.iOSSimulator, "SimulatorFramework"),
        (.tvOS, "TVFramework"),
        (.tvOSSimulator, "TVSimulatorFramework"),
        (.watchOS, "WatchFramework"),
        (.watchOSSimulator, "WatchSimulatorFramework"),
        (.visionOS, "VisionFramework"),
        (.visionOSSimulator, "VisionSimulatorFramework"),
    ])
    func generate_usesBinaryFrameworkName(sdk: SDK, expectedName: String) async throws {
        let root = TemporaryDirectory.url
        let artifact = root.appending(component: "Alias.xcframework")
        let libraries: [[String: String]] = [
            ["SupportedPlatform": "macos", "LibraryPath": "MacFramework.framework"],
            ["SupportedPlatform": "macos", "LibraryPath": "MacFramework.framework"],
            ["SupportedPlatform": "ios", "SupportedPlatformVariant": "maccatalyst", "LibraryPath": "CatalystFramework.framework"],
            ["SupportedPlatform": "ios", "LibraryPath": "DeviceFramework.framework"],
            ["SupportedPlatform": "ios", "SupportedPlatformVariant": "simulator", "LibraryPath": "SimulatorFramework.framework"],
            ["SupportedPlatform": "tvos", "LibraryPath": "TVFramework.framework"],
            ["SupportedPlatform": "tvos", "SupportedPlatformVariant": "simulator", "LibraryPath": "TVSimulatorFramework.framework"],
            ["SupportedPlatform": "watchos", "LibraryPath": "WatchFramework.framework"],
            ["SupportedPlatform": "watchos", "SupportedPlatformVariant": "simulator", "LibraryPath": "WatchSimulatorFramework.framework"],
            ["SupportedPlatform": "xros", "LibraryPath": "VisionFramework.framework"],
            ["SupportedPlatform": "xros", "SupportedPlatformVariant": "simulator", "LibraryPath": "VisionSimulatorFramework.framework"],
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: ["AvailableLibraries": libraries], format: .xml, options: 0)
        try fileSystem.writeFileContents(artifact.appending(component: "Info.plist"), data: plist)

        let moduleMap = try await generateModuleMap(forBinaryArtifact: artifact, sdk: sdk)

        #expect(moduleMap.contains("link framework \"\(expectedName)\""))
        #expect(!moduleMap.contains("link framework \"Alias\""))
    }

    @Test(.temporaryDirectory, arguments: [
        [["SupportedPlatform": "ios", "LibraryPath": "Actual.framework"]],
        [["SupportedPlatform": "macos", "LibraryPath": "libActual.a"]],
        [
            ["SupportedPlatform": "macos", "LibraryPath": "First.framework"],
            ["SupportedPlatform": "macos", "LibraryPath": "Second.framework"],
        ],
    ])
    func generate_preservesBinaryTargetNameWhenFrameworkCannotBeDetermined(libraries: [[String: String]]) async throws {
        let root = TemporaryDirectory.url
        let artifact = root.appending(component: "Alias.xcframework")
        let plist = try PropertyListSerialization.data(fromPropertyList: ["AvailableLibraries": libraries], format: .xml, options: 0)
        try fileSystem.writeFileContents(artifact.appending(component: "Info.plist"), data: plist)

        let moduleMap = try await generateModuleMap(forBinaryArtifact: artifact)
        #expect(moduleMap.contains("link framework \"Alias\""))
    }

    @Test(.temporaryDirectory)
    func generate_preservesBinaryTargetNameWhenInfoPlistIsMissing() async throws {
        let artifact = TemporaryDirectory.url.appending(component: "Alias.xcframework")
        let moduleMap = try await generateModuleMap(forBinaryArtifact: artifact)
        #expect(moduleMap.contains("link framework \"Alias\""))
    }

    @Test(.temporaryDirectory)
    func generate_preservesBinaryTargetNameWhenInfoPlistIsInvalid() async throws {
        let artifact = TemporaryDirectory.url.appending(component: "Alias.xcframework")
        try fileSystem.writeFileContents(artifact.appending(component: "Info.plist"), data: Data("invalid".utf8))

        let moduleMap = try await generateModuleMap(forBinaryArtifact: artifact)
        #expect(moduleMap.contains("link framework \"Alias\""))
    }

    private func generateModuleMap(forBinaryArtifact artifact: URL, sdk: SDK = .macOS) async throws -> String {
        let root = artifact.deletingLastPathComponent()
        let binary = try ResolvedGraphFixtures.resolvedModule(
            name: "Alias", targetType: "binary", resolvedModuleType: .binary(.local(artifact))
        )
        let target = try ResolvedGraphFixtures.resolvedModule(name: "MyTarget", dependencies: [.module(binary, conditions: [])])
        return try await generateModuleMap(
            for: root, moduleName: "MyTarget", keepPublicHeadersStructure: false,
            outputDirectory: root, resolvedTarget: target, sdk: sdk
        )
    }

    private func generateModuleMap(
        for packageDirectory: URL,
        moduleName: String,
        keepPublicHeadersStructure: Bool,
        outputDirectory: URL,
        resolvedTarget overrideResolvedTarget: ResolvedModule? = nil,
        sdk: SDK = .macOS
    ) async throws -> String {
        let packageLocator = PackageLocatorMock(packageDirectory: outputDirectory)
        let generator = FrameworkModuleMapGenerator(
            packageLocator: packageLocator,
            fileSystem: fileSystem
        )

        let resolvedTarget: ResolvedModule
        if let overrideResolvedTarget {
            resolvedTarget = overrideResolvedTarget
        } else {
            let descriptionPackage = try await DescriptionPackage(
                packageDirectory: packageDirectory,
                mode: .createPackage,
                resolvedPackagesCachePolicies: [],
                onlyUseVersionsFromResolvedFile: false
            )
            resolvedTarget = try #require(descriptionPackage.graph.module(for: moduleName))
        }
        let generatedModuleMapPath = try generator.generate(
            resolvedTarget: resolvedTarget,
            sdk: sdk,
            keepPublicHeadersStructure: keepPublicHeadersStructure
        )

        let generatedModuleMapData = try Data(contentsOf: #require(generatedModuleMapPath))
        let generatedModuleMapContents = String(decoding: generatedModuleMapData, as: UTF8.self)
        return generatedModuleMapContents
    }
}
