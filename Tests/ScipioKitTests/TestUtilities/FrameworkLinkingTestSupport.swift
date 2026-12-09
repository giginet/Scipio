import Foundation
@testable @_spi(Internals) import ScipioKit

enum FrameworkLinkingTestSupport {
    static func buildPackage(
        packageDirectory: URL,
        mode: Runner.Mode,
        options: Runner.Options,
        outputDirectory: URL
    ) async throws {
        let runner = Runner(mode: mode, options: options)
        try await runner.run(packageDirectory: packageDirectory, frameworkOutputDir: .custom(outputDirectory))
    }

    static func loadCommands(in binaryURL: URL) async throws -> String {
        let executionResult = try await ProcessExecutor().execute("/usr/bin/otool", "-l", binaryURL.path(percentEncoded: false))
        return try executionResult.unwrapOutput()
    }
}
