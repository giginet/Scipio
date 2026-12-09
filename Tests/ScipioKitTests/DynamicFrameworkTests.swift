import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit

private let fixturePath = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .appending(components: "Resources", "Fixtures")

@Suite(.serialized)
struct DynamicFrameworkTests {
    private let fileManager: FileManager = .default

    @Test(
        arguments: [FrameworkType.dynamic, .mergeable]
    )
    func otherLDFlags(frameworkType: FrameworkType) async throws {
        let packageName = "DynamicFrameworkOtherLDFlagsTestPackage"

        let outputDir = fileManager.temporaryDirectory
            .appending(components: "Scipio", packageName)

        defer {
            _ = try? FileManager.default.removeItem(atPath: outputDir.path)
        }

        try await FrameworkLinkingTestSupport.buildPackage(
            packageDirectory: fixturePath.appending(component: packageName),
            mode: .prepareDependencies,
            options: .init(
                baseBuildOptions: .init(
                    buildConfiguration: .release,
                    isSimulatorSupported: false,
                    isDebugSymbolsEmbedded: false,
                    frameworkType: .static,
                    enableLibraryEvolution: false
                ),
                buildOptionsMatrix: [
                    "UsableFromInlinePackage": .init(frameworkType: frameworkType),
                ],
                shouldOnlyUseVersionsFromResolvedFile: true,
                frameworkCachePolicies: .disabled,
                overwrite: true,
                verbose: false
            ),
            outputDirectory: outputDir
        )

        let frameworkName = "UsableFromInlinePackage"
        let xcFrameworkPath = outputDir.appending(component: "\(frameworkName).xcframework")
        let frameworkLinks = [
            ("ios-arm64", ["ClangModule", "ClangModuleForIOS"], ["ClangModuleForMacOS"]),
            ("macos-arm64_x86_64", ["ClangModule", "ClangModuleForMacOS"], ["ClangModuleForIOS"]),
        ]

        for (destination, expectedFrameworkLinks, unexpectedFrameworkLinks) in frameworkLinks {
            let binaryPath = xcFrameworkPath.appending(
                components: destination, "\(frameworkName).framework", frameworkName
            )
            let loadCommands = try await FrameworkLinkingTestSupport.loadCommands(in: binaryPath)

            for dependencyName in expectedFrameworkLinks {
                #expect(loadCommands.contains(dependencyName), "\(dependencyName) must be linked to \(frameworkName) for \(destination).")
            }
            for dependencyName in unexpectedFrameworkLinks {
                #expect(!loadCommands.contains(dependencyName), "\(dependencyName) must NOT be linked to \(frameworkName) for \(destination).")
            }
        }
    }
}
