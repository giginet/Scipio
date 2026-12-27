import Foundation
import ScipioKit

enum CommandType {
    case create(platformSpecifier: Runner.Options.PlatformSpecifier)
    case prepare(
        frameworkCachePolicies: [Runner.Options.FrameworkCachePolicy],
        resolvedPackagesCachePolicies: [Runner.Options.ResolvedPackagesCachePolicy],
        experimentalSkipResolve: Bool
    )

    var mode: Runner.Mode {
        switch self {
        case .create:
            return .createPackage
        case .prepare:
            return .prepareDependencies
        }
    }

    var platformSpecifier: Runner.Options.PlatformSpecifier {
        switch self {
        case .create(let platform):
            return platform
        case .prepare:
            return .manifest
        }
    }

    var frameworkCachePolicies: [Runner.Options.FrameworkCachePolicy] {
        switch self {
        case .create:
            return .disabled
        case .prepare(let cachePolicies, _, _):
            return cachePolicies
        }
    }

    var experimentalSkipResolve: Bool {
        switch self {
        case .create:
            return false
        case .prepare(_, _, let experimentalSkipResolve):
            return experimentalSkipResolve
        }
    }
}

extension Runner {
    init(commandType: CommandType, buildOptions: BuildOptionGroup, globalOptions: GlobalOptionGroup) {
        // FIXME it's strange to raise the error here, but it will be removed in a future release
        if buildOptions.shouldBuildStaticFramework {
            fatalError("--static is deprecated. Use `-framework-type static` instead.")
        }

        let baseBuildOptions = Runner.Options.BuildOptions(
            buildConfiguration: buildOptions.buildConfiguration,
            platforms: commandType.platformSpecifier,
            isSimulatorSupported: buildOptions.supportSimulators,
            isDebugSymbolsEmbedded: buildOptions.embedDebugSymbols,
            frameworkType: buildOptions.frameworkType,
            enableLibraryEvolution: buildOptions.shouldEnableLibraryEvolution,
            stripStaticDWARFSymbols: buildOptions.shouldStripDWARFSymbols
        )
        let runnerOptions = Runner.Options(
            baseBuildOptions: baseBuildOptions,
            shouldOnlyUseVersionsFromResolvedFile: buildOptions.shouldOnlyUseVersionsFromResolvedFile,
            frameworkCachePolicies: Self.frameworkCachePolicies(from: commandType),
            resolvedPackagesCachePolicies: Self.resolvedPackagesCachePolicies(from: commandType),
            overwrite: buildOptions.overwrite,
            verbose: globalOptions.verbose,
            experimentalSkipResolve: commandType.experimentalSkipResolve
        )
        self.init(mode: commandType.mode, options: runnerOptions)
    }

    private static func frameworkCachePolicies(from commandType: CommandType) -> [Runner.Options.FrameworkCachePolicy] {
        switch commandType {
        case .create:
            return .disabled
        case .prepare(let cachePolicies, _, _):
            return cachePolicies
        }
    }

    private static func resolvedPackagesCachePolicies(from commandType: CommandType) -> [Runner.Options.ResolvedPackagesCachePolicy] {
        switch commandType {
        case .create:
            return .disabled
        case .prepare(_, let cachePolicies, _):
            return cachePolicies
        }
    }
}
