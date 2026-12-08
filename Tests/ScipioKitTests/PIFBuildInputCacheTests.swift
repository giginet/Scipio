import Foundation
import Testing
@testable import ScipioKit

struct PIFBuildInputCacheTests {
    @Test(.temporaryDirectory)
    func reusesInputsAcrossBuildOptionsChanges() async throws {
        let packageDirectory = TemporaryDirectory.url
        let fixture = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(components: "Resources", "Fixtures", "SettingsPackage")
        for component in ["Package.swift", "Sources"] {
            try FileManager.default.copyItem(
                at: fixture.appending(component: component),
                to: packageDirectory.appending(component: component)
            )
        }
        let package = try await DescriptionPackage(
            packageDirectory: packageDirectory,
            mode: .createPackage,
            resolvedPackagesCachePolicies: [],
            onlyUseVersionsFromResolvedFile: false
        )
        let fileSystem = LocalFileSystem.default
        let xcodeContents = packageDirectory.appending(components: "Xcode.app", "Contents")
        let developerDirectory = xcodeContents.appending(component: "Developer")
        let buildToolPath = xcodeContents.appending(
            path: "SharedFrameworks/SwiftBuild.framework/Versions/A/Support/swbuild"
        )
        try fileSystem.writeFileContents(buildToolPath, data: Data())
        let executor = StubbableExecutor { arguments in
            let output: String
            switch arguments.dropFirst().first {
            case "swift": output = Self.pif
            case "xcode-select": output = "\(developerDirectory.path(percentEncoded: false))\n"
            case "--sdk", "--find": output = "/Toolchain/\(arguments[2])\n"
            case "arch": output = "arm64"
            default: throw UnexpectedCommand(arguments: arguments)
            }
            return StubbableExecutorResult(arguments: arguments, success: output)
        }
        let cache = PIFBuildInputCache(
            descriptionPackage: package,
            buildOptionsMatrix: [:],
            macroContext: nil,
            fileSystem: fileSystem,
            executor: executor
        )
        defer { cache.removeGeneratedFiles() }

        let baseOptions = options(enableLibraryEvolution: false)
        let overriddenOptions = options(enableLibraryEvolution: true)
        let first = try await cache.inputs(for: .iOS, buildOptions: baseOptions)
        let originalPIF = try String(contentsOf: first.pifPath, encoding: .utf8)
        let originalParameters = try Data(contentsOf: first.buildParametersPath)

        let overridden = try await cache.inputs(for: .iOS, buildOptions: overriddenOptions)
        let simulator = try await cache.inputs(for: .iOSSimulator, buildOptions: baseOptions)
        let reused = try await cache.inputs(for: .iOS, buildOptions: baseOptions)

        #expect(reused.pifPath == first.pifPath)
        #expect(reused.buildParametersPath == first.buildParametersPath)
        #expect(try String(contentsOf: reused.pifPath, encoding: .utf8) == originalPIF)
        #expect(try Data(contentsOf: reused.buildParametersPath) == originalParameters)
        #expect(!originalPIF.contains("SWIFT_EMIT_MODULE_INTERFACE"))
        #expect(try String(contentsOf: overridden.pifPath, encoding: .utf8).contains("SWIFT_EMIT_MODULE_INTERFACE"))
        #expect(try Data(contentsOf: overridden.buildParametersPath) != originalParameters)
        #expect(try String(contentsOf: simulator.pifPath, encoding: .utf8).contains("iphonesimulator"))
        #expect(try Data(contentsOf: simulator.buildParametersPath) != originalParameters)
        #expect(try await cache.buildToolPath() == buildToolPath.standardizedFileURL)
        #expect(try await cache.buildToolPath() == buildToolPath.standardizedFileURL)

        let calls = await executor.calledArguments
        #expect(calls.count(where: { $0.contains("dump-pif") }) == 3)
        #expect(calls.count(where: { $0.contains("arch") }) == 3)
        #expect(calls.count(where: { $0.contains("--show-sdk-path") }) == 2)
        #expect(calls.count(where: { $0.contains("xcode-select") }) == 1)
    }

    private func options(enableLibraryEvolution: Bool) -> BuildOptions {
        BuildOptions(
            buildConfiguration: .release,
            isDebugSymbolsEmbedded: false,
            frameworkType: .static,
            sdks: [.iOS, .iOSSimulator],
            extraFlags: nil,
            extraBuildParameters: ["SCIPIO_TEST_SETTING": enableLibraryEvolution ? "YES" : "NO"],
            enableLibraryEvolution: enableLibraryEvolution,
            keepPublicHeadersStructure: false,
            customFrameworkModuleMapContents: nil,
            stripStaticDWARFSymbols: false
        )
    }

    private struct UnexpectedCommand: Error {
        let arguments: [String]
    }

    private static let pif = """
        [{"type":"target","contents":{
            "name":"SettingsPackage",
            "productTypeIdentifier":"com.apple.product-type.objfile",
            "buildConfigurations":[{
                "name":"Release",
                "buildSettings":{},
                "impartedBuildProperties":{"buildSettings":{}}
            }]
        }}]
        """
}
