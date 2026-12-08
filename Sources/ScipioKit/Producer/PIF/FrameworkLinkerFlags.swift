import PIFKit
import ScipioKitCore

enum FrameworkLinkerFlags {
    static func groupedByPlatformFilter(for dependencies: [ResolvedModule.Dependency]) -> [[PIFKit.Platform]?: [String]] {
        let modulesByPlatform = dependencies.reduce(into: [[PIFKit.Platform]?: [ResolvedModule]]()) { result, dependency in
            guard case .module(let module, let conditions) = dependency else {
                return
            }
            if conditions.isEmpty {
                result[nil, default: []].append(module)
                return
            }
            for condition in conditions {
                let platforms = condition.platformNames.compactMap {
                    PIFKit.Platform(rawValue: $0)
                }
                result[platforms, default: []].append(module)

                if condition.config != nil {
                    // FIXME: Handle config condition
                }

                if condition.traits != nil {
                    // FIXME: Handle trait condition
                }
            }
        }

        return modulesByPlatform.mapValues { modules in
            modules.flatMap { ["-framework", $0.c99name] }
        }
    }
}
