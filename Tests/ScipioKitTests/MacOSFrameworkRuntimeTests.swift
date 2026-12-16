import CacheStorage
import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit

@Suite(.serialized)
struct MacOSFrameworkRuntimeTests {
    private let fileSystem = LocalFileSystem.default
    private let executor = ProcessExecutor()
    private let samplePackageFixturePath = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .appending(components: "Resources", "Fixtures", "MacOSFrameworkRuntimePackage")

    @Test("macOS frameworks can be linked and loaded", .temporaryDirectory, arguments: [
        FrameworkType.dynamic, .mergeable, .static,
    ])
    func frameworkCanBeLoaded(frameworkType: FrameworkType) async throws {
        let packageDirectory = samplePackageFixturePath
        let outputDirectory = TemporaryDirectory.url.appending(component: "XCFrameworks")
        let frameworkVersion = frameworkType == .mergeable ? "B" : "A"

        let runner = Runner(mode: .createPackage, options: .init(
            baseBuildOptions: .init(
                platforms: .specific([.macOS, .iOS]),
                frameworkType: frameworkType,
                extraBuildParameters: frameworkType == .mergeable ? ["FRAMEWORK_VERSION": "B"] : nil,
                stripStaticDWARFSymbols: frameworkType == .static
            ),
            frameworkCachePolicies: .disabled
        ))
        try await runner.run(packageDirectory: packageDirectory, frameworkOutputDir: .custom(outputDirectory))

        let sampleSlicePath = outputDirectory.appending(components: "Sample.xcframework", "macos-arm64_x86_64")
        let helperSlicePath = outputDirectory.appending(components: "Helper.xcframework", "macos-arm64_x86_64")
        let sampleFrameworkPath = sampleSlicePath.appending(component: "Sample.framework")
        let helperFrameworkPath = helperSlicePath.appending(component: "Helper.framework")
        for (frameworkPath, frameworkName) in [(sampleFrameworkPath, "Sample"), (helperFrameworkPath, "Helper")] {
            #expect(fileSystem.isSymlink(frameworkPath.appending(component: frameworkName)))
            #expect(fileSystem.exists(frameworkPath.appending(components: "Versions", frameworkVersion, frameworkName)))
        }
        #expect(fileSystem.exists(helperFrameworkPath.appending(components: "Headers", "Helper.h")))
        #expect(fileSystem.exists(helperFrameworkPath.appending(components: "Modules", "module.modulemap")))
        #expect(fileSystem.exists(sampleFrameworkPath.appending(components: "Resources", "Sample_Sample.bundle")))
        let iosFrameworkPath = outputDirectory.appending(components: "Sample.xcframework", "ios-arm64", "Sample.framework")
        #expect(fileSystem.isFile(iosFrameworkPath.appending(component: "Sample")))
        #expect(!fileSystem.isSymlink(iosFrameworkPath.appending(component: "Sample")))

        let basicClientSourcePath = packageDirectory.appending(components: "Clients", "BasicClient.swift")
        let resourceClientSourcePath = packageDirectory.appending(components: "Clients", "ResourceClient.swift")
        let frameworkFlags = ["-framework", "Sample", "-framework", "Helper"]
        let clientOutput = try await compileAndRunClient(
            clientSourcePath: frameworkType == .static ? basicClientSourcePath : resourceClientSourcePath,
            sampleSlicePath: sampleSlicePath,
            helperSlicePath: helperSlicePath,
            frameworkFlags: frameworkFlags
        )
        #expect(clientOutput == (frameworkType == .static ? "42" : "42\nresource"))
        if frameworkType == .mergeable {
            let mergeFlags = [
                "-Xlinker", "-merge_framework", "-Xlinker", "Sample",
                "-Xlinker", "-merge_framework", "-Xlinker", "Helper",
            ]
            let mergedClientOutput = try await compileAndRunClient(
                clientSourcePath: basicClientSourcePath,
                sampleSlicePath: sampleSlicePath,
                helperSlicePath: helperSlicePath,
                frameworkFlags: mergeFlags
            )
            #expect(mergedClientOutput == "42")
        }
        if frameworkType == .dynamic {
            let restoredDirectory = TemporaryDirectory.url.appending(component: "restored")
            try fileSystem.createDirectory(restoredDirectory, recursive: true)
            let localDiskCacheStorage = LocalDiskCacheStorage(baseURL: TemporaryDirectory.url.appending(component: "cache"))
            for frameworkName in ["Sample", "Helper"] {
                let cacheKey = FrameworkCacheKey(targetName: frameworkName)
                await localDiskCacheStorage.cacheFramework(outputDirectory.appending(component: "\(frameworkName).xcframework"), for: cacheKey)
                try await localDiskCacheStorage.fetchArtifacts(for: cacheKey, to: restoredDirectory)
            }
            let restoredClientOutput = try await compileAndRunClient(
                clientSourcePath: resourceClientSourcePath,
                sampleSlicePath: restoredDirectory.appending(components: "Sample.xcframework", "macos-arm64_x86_64"),
                helperSlicePath: restoredDirectory.appending(components: "Helper.xcframework", "macos-arm64_x86_64"),
                frameworkFlags: frameworkFlags
            )
            #expect(restoredClientOutput == "42\nresource")
            for frameworkPath in [sampleFrameworkPath, helperFrameworkPath] {
                _ = try await executor.execute("/usr/bin/codesign", "--force", "--sign", "-", frameworkPath.path).unwrapOutput()
                _ = try await executor.execute("/usr/bin/codesign", "--verify", "--strict", frameworkPath.path).unwrapOutput()
            }
        }
    }

    private func compileAndRunClient(
        clientSourcePath: URL,
        sampleSlicePath: URL,
        helperSlicePath: URL,
        frameworkFlags: [String]
    ) async throws -> String {
        let clientExecutablePath = TemporaryDirectory.url.appending(component: "client")
        let searchFlags = ["-F", sampleSlicePath.path, "-F", helperSlicePath.path]
        let rpathFlags = [
            "-Xlinker", "-rpath", "-Xlinker", sampleSlicePath.path,
            "-Xlinker", "-rpath", "-Xlinker", helperSlicePath.path,
        ]
        let swiftCompilerCommand = ["/usr/bin/xcrun", "swiftc", "-o", clientExecutablePath.path] + searchFlags
        _ = try await executor.execute(swiftCompilerCommand + [clientSourcePath.path] + frameworkFlags + rpathFlags)
            .unwrapOutput()
        let clientOutput = try await executor.execute(clientExecutablePath.path).unwrapOutput()
        return clientOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate struct FrameworkCacheKey {
        let targetName: String
    }
}

extension MacOSFrameworkRuntimeTests.FrameworkCacheKey: CacheKey {}
