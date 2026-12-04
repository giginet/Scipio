import Foundation

/// Caches build inputs for one serial framework build loop.
final class PIFBuildInputCache {
    struct Inputs {
        let pifPath: URL
        let buildParametersPath: URL
    }

    private struct SDKCache {
        let toolchain: UserToolchain
        var inputsByOptions: [BuildOptions: Inputs] = [:]
    }

    private let descriptionPackage: DescriptionPackage
    private let buildOptionsMatrix: [String: BuildOptions]
    private let macroContext: MacroBuildContext?
    private let inputDirectory: URL
    private let fileSystem: any FileSystem
    private let executor: any Executor

    private var cachesBySDK: [SDK: SDKCache] = [:]
    private var cachedBuildToolPath: URL?

    init(
        descriptionPackage: DescriptionPackage,
        buildOptionsMatrix: [String: BuildOptions],
        macroContext: MacroBuildContext?,
        fileSystem: some FileSystem,
        executor: some Executor = ProcessExecutor()
    ) {
        self.descriptionPackage = descriptionPackage
        self.buildOptionsMatrix = buildOptionsMatrix
        self.macroContext = macroContext
        self.inputDirectory = descriptionPackage.workspaceDirectory.appending(components: "BuildInputs", UUID().uuidString)
        self.fileSystem = fileSystem
        self.executor = executor
    }

    func inputs(for sdk: SDK, buildOptions: BuildOptions) async throws -> Inputs {
        let sdkCache = cachesBySDK[sdk]
        if let inputs = sdkCache?.inputsByOptions[buildOptions] {
            return inputs
        }

        let toolchain = if let sdkCache {
            sdkCache.toolchain
        } else {
            try await ToolchainGenerator(executor: executor).resolve(for: sdk)
        }

        // Each set of options needs its own files for this SDK.
        let optionsIndex = sdkCache?.inputsByOptions.count ?? 0
        let destinationDir = inputDirectory.appending(components: sdk.settingValue, String(optionsIndex))
        let buildParametersGenerator = BuildParametersGenerator(
            buildOptions: buildOptions,
            fileSystem: fileSystem,
            executor: executor
        )
        let buildParameters = await buildParametersGenerator.generate(from: buildOptions, toolchain: toolchain)
        let pifGenerator = try PIFGenerator(
            packageName: descriptionPackage.name,
            packageLocator: descriptionPackage,
            allModules: descriptionPackage.graph.allModules,
            toolchainLibDirectory: toolchain.toolchainLibDir,
            buildOptions: buildOptions,
            buildOptionsMatrix: buildOptionsMatrix,
            macroPlan: macroContext?.plan,
            macroPlugins: macroContext?.plugins ?? [:],
            executor: executor,
            fileSystem: fileSystem
        )
        let pifPath = try await pifGenerator.generateJSON(for: sdk, destinationDir: destinationDir)
        let buildParametersPath = try buildParametersGenerator.generate(
            for: sdk,
            buildParameters: buildParameters,
            destinationDir: destinationDir
        )
        let inputs = Inputs(pifPath: pifPath, buildParametersPath: buildParametersPath)
        cachesBySDK[sdk, default: SDKCache(toolchain: toolchain)].inputsByOptions[buildOptions] = inputs
        return inputs
    }

    func removeGeneratedFiles() {
        try? fileSystem.removeFileTree(inputDirectory)
    }

    func buildToolPath() async throws -> URL {
        if let cachedBuildToolPath {
            return cachedBuildToolPath
        }

        let path = try await XCBuildClient.resolveBuildToolPath(fileSystem: fileSystem, executor: executor)
        cachedBuildToolPath = path
        return path
    }
}
