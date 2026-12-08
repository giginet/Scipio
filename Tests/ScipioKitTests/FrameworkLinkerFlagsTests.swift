import PackageManifestKit
import PIFKit
import Testing
@testable import ScipioKit
@testable import ScipioKitCore

struct FrameworkLinkerFlagsTests {
    @Test
    func groupsFlagsByPlatformInDependencyOrder() throws {
        let first = try ResolvedGraphFixtures.resolvedModule(name: "First")
        let conditional = try ResolvedGraphFixtures.resolvedModule(name: "Conditional")
        let second = try ResolvedGraphFixtures.resolvedModule(name: "Second")
        let mangled = try ResolvedGraphFixtures.resolvedModule(name: "Module-Name")

        let flags = FrameworkLinkerFlags.groupedByPlatformFilter(for: [
            .module(first, conditions: []),
            .module(conditional, conditions: [
                .init(platformNames: ["ios"]),
                .init(platformNames: ["macos", "ios"]),
            ]),
            .module(second, conditions: [.init(platformNames: ["ios"])]),
            .module(mangled, conditions: []),
        ])

        let expected: [[PIFKit.Platform]?: [String]] = [
            nil: ["-framework", "First", "-framework", "Module_Name"],
            [.iOS]: ["-framework", "Conditional", "-framework", "Second"],
            [.macOS, .iOS]: ["-framework", "Conditional"],
        ]
        #expect(flags == expected)
    }

    @Test
    func preservesRepeatedConditionsForSamePlatform() throws {
        let module = try ResolvedGraphFixtures.resolvedModule(name: "Module")

        let flags = FrameworkLinkerFlags.groupedByPlatformFilter(for: [
            .module(module, conditions: [
                .init(platformNames: ["ios"]),
                .init(platformNames: ["ios"]),
                .init(platformNames: ["ios"], config: "debug"),
                .init(platformNames: ["ios"], config: "release"),
            ]),
        ])

        #expect(flags == [
            [.iOS]: ["-framework", "Module", "-framework", "Module", "-framework", "Module", "-framework", "Module"],
        ])
    }

    @Test
    func distinguishesUnconditionalAndEmptyPlatformFilters() throws {
        let unconditional = try ResolvedGraphFixtures.resolvedModule(name: "Unconditional")
        let configuration = try ResolvedGraphFixtures.resolvedModule(name: "Configuration")
        let trait = try ResolvedGraphFixtures.resolvedModule(name: "Trait")
        let unknown = try ResolvedGraphFixtures.resolvedModule(name: "Unknown")

        let flags = FrameworkLinkerFlags.groupedByPlatformFilter(for: [
            .module(unconditional, conditions: []),
            .module(configuration, conditions: [.init(config: "release")]),
            .module(trait, conditions: [.init(traits: ["Feature"])]),
            .module(unknown, conditions: [.init(platformNames: ["linux"])]),
        ])

        let expected: [[PIFKit.Platform]?: [String]] = [
            nil: ["-framework", "Unconditional"],
            []: ["-framework", "Configuration", "-framework", "Trait", "-framework", "Unknown"],
        ]
        #expect(flags == expected)
    }

    @Test
    func filtersUnknownPlatformsAndIgnoresConfigurationAndTrait() throws {
        let mixed = try ResolvedGraphFixtures.resolvedModule(name: "Mixed")
        let platformWithConfigurationAndTrait = try ResolvedGraphFixtures.resolvedModule(name: "PlatformWithConfigurationAndTrait")

        let flags = FrameworkLinkerFlags.groupedByPlatformFilter(for: [
            .module(mixed, conditions: [.init(platformNames: ["linux", "ios"])]),
            .module(platformWithConfigurationAndTrait, conditions: [.init(platformNames: ["ios"], config: "debug", traits: ["Feature"])]),
        ])

        #expect(flags == [
            [.iOS]: ["-framework", "Mixed", "-framework", "PlatformWithConfigurationAndTrait"],
        ])
    }

    @Test
    func ignoresProductDependencies() throws {
        let module = try ResolvedGraphFixtures.resolvedModule(name: "ActualModule")
        let product = try ResolvedGraphFixtures.resolvedProduct(name: "PublicProduct", modules: [module])

        #expect(FrameworkLinkerFlags.groupedByPlatformFilter(for: [.product(product, conditions: [])]).isEmpty)
    }

    @Test
    func productDependenciesUseModuleNamesAfterTraversal() throws {
        let module = try ResolvedGraphFixtures.resolvedModule(name: "ActualModule")
        let product = try ResolvedGraphFixtures.resolvedProduct(name: "PublicProduct", modules: [module])
        let client = try ResolvedGraphFixtures.resolvedModule(name: "Client", dependencies: [.product(product, conditions: [])])

        #expect(FrameworkLinkerFlags.groupedByPlatformFilter(for: client.recursiveFrameworkLinkableDependencies()) == [
            nil: ["-framework", "ActualModule"],
        ])
    }
}
