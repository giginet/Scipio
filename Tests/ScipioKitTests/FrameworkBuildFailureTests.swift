import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit

private let fixturePath = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(components: "Resources", "Fixtures")

@Suite(.serialized)
struct FrameworkBuildFailureTests {
    private let fileSystem = LocalFileSystem.default

    @Test(.temporaryDirectory, arguments: [FrameworkType.static, .dynamic, .mergeable])
    func headerCollision(frameworkType: FrameworkType) async throws {
        let package = fixturePath.appending(component: "HeaderCollision")
        let output = TemporaryDirectory.url.appending(component: "output")
        let runner = makeRunner(frameworkType: frameworkType)

        let error = await #expect(throws: Runner.Error.self) {
            try await runner.run(packageDirectory: package, frameworkOutputDir: .custom(output))
        }
        guard case .compilerError(let underlying)? = error,
              case .alreadyExistsAtDestination(let path)? = underlying as? FileSystemError else {
            Issue.record("Expected the header collision error, got \(String(describing: error))")
            return
        }
        #expect(path.lastPathComponent == "shared.h")
        #expect(!fileSystem.exists(output.appending(component: "HeaderCollision.xcframework")))

        let preservingRunner = makeRunner(frameworkType: frameworkType, keepPublicHeadersStructure: true)
        try await preservingRunner.run(packageDirectory: package, frameworkOutputDir: .custom(output))

        let framework = output.appending(components: "HeaderCollision.xcframework", "ios-arm64", "HeaderCollision.framework")
        for path in ["Headers/a/shared.h", "Headers/b/shared.h", "Modules/module.modulemap", "Info.plist"] {
            #expect(fileSystem.exists(framework.appending(path: path)))
        }
    }

    @Test("Headers that only include another header with the same name don't collide with it", .temporaryDirectory)
    func forwardingHeaders() async throws {
        let package = fixturePath.appending(component: "ClangPackageWithForwardingHeaders")
        let output = TemporaryDirectory.url.appending(component: "output")

        let runner = makeRunner(frameworkType: .dynamic)
        try await runner.run(packageDirectory: package, frameworkOutputDir: .custom(output))

        let framework = output.appending(components: "some_lib.xcframework", "ios-arm64", "some_lib.framework")
        for header in ["a.h", "b.h"] {
            #expect(
                try fileSystem.readFileContents(framework.appending(components: "Headers", header))
                    == fileSystem.readFileContents(package.appending(component: header))
            )
        }
        #expect(fileSystem.exists(framework.appending(component: "Info.plist")))
        let moduleMap = try fileSystem.readFileContents(framework.appending(components: "Modules", "module.modulemap"))
        #expect(String(decoding: moduleMap, as: UTF8.self) == """
        framework module some_lib {
            header "a.h"
            header "b.h"
            export *
        }
        """)
    }

    @Test(.temporaryDirectory)
    func existingOutputSurvivesAssemblyFailure() async throws {
        let package = fixturePath.appending(component: "HeaderCollision")
        let output = TemporaryDirectory.url.appending(component: "output")
        let marker = output.appending(components: "HeaderCollision.xcframework", "marker")
        try fileSystem.writeFileContents(marker, string: "existing output")

        let runner = makeRunner(frameworkType: .static, overwrite: true)
        await #expect(throws: Runner.Error.self) {
            try await runner.run(packageDirectory: package, frameworkOutputDir: .custom(output))
        }
        #expect(try fileSystem.readFileContents(marker) == Data("existing output".utf8))
    }

    @Test(.temporaryDirectory)
    func simulatorFailureDoesNotCombineDeviceFramework() async throws {
        let package = fixturePath.appending(component: "PackageWithSimulatorOnlyCompileError")
        let output = TemporaryDirectory.url.appending(component: "output")
        let runner = makeRunner(frameworkType: .static, supportSimulators: true)

        let error = await #expect(throws: Runner.Error.self) {
            try await runner.run(packageDirectory: package, frameworkOutputDir: .custom(output))
        }
        guard case .compilerError(let underlying)? = error,
              case .terminated(let message)? = underlying as? ProcessExecutorError else {
            Issue.record("Expected the simulator build error, got \(String(describing: error))")
            return
        }
        #expect(message?.contains("build failed") == true)
        let deviceFramework = package.appending(
            components: ".build", "scipio", "AssembledFrameworks", "Release-iphoneos", "SimulatorOnlyCompileError.framework"
        )
        #expect(fileSystem.exists(deviceFramework))
        #expect(!fileSystem.exists(output.appending(component: "SimulatorOnlyCompileError.xcframework")))
    }

    private func makeRunner(
        frameworkType: FrameworkType,
        keepPublicHeadersStructure: Bool = false,
        supportSimulators: Bool = false,
        overwrite: Bool = false
    ) -> Runner {
        Runner(mode: .createPackage, options: .init(
            baseBuildOptions: .init(
                platforms: .specific([.iOS]),
                isSimulatorSupported: supportSimulators,
                frameworkType: frameworkType,
                keepPublicHeadersStructure: keepPublicHeadersStructure
            ),
            frameworkCachePolicies: .disabled,
            resolvedPackagesCachePolicies: .disabled,
            overwrite: overwrite
        ))
    }
}
