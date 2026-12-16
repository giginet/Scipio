import PackageManifestKit
import ScipioKitCore
import Testing
@testable import ScipioKit

struct ResolvedModuleDependencyConditionsTests {
    @Test(arguments: [
        ([], "ios", true),
        ([.init(platformNames: ["linux", "ios"])], "ios", true),
        ([.init(platformNames: ["linux", "windows"])], "ios", false),
        ([.init(platformNames: ["ios", "macos"]), .init(platformNames: ["ios"])], "ios", true),
        ([.init(platformNames: ["ios"]), .init(platformNames: ["macos"])], "ios", false),
        ([.init(config: "release"), .init(traits: ["Feature"])], "ios", true),
        ([.init(platformNames: ["ios"], config: "release", traits: ["Feature"])], "ios", true),
        ([.init(platformNames: ["macos"], config: "release", traits: ["Feature"])], "ios", false),
    ] as [([PackageCondition], String, Bool)])
    func matchesPlatform(testCase: (conditions: [PackageCondition], platform: String, expected: Bool)) throws {
        let module = try ResolvedGraphFixtures.resolvedModule(name: "Library")
        let moduleDependency = ResolvedModule.Dependency.module(module, conditions: testCase.conditions)
        #expect(moduleDependency.conditions == testCase.conditions)
        #expect(moduleDependency.matchesPlatform(testCase.platform) == testCase.expected)

        let product = try ResolvedGraphFixtures.resolvedProduct(name: "LibraryProduct", modules: [module])
        let productDependency = ResolvedModule.Dependency.product(product, conditions: testCase.conditions)
        #expect(productDependency.conditions == testCase.conditions)
        #expect(productDependency.matchesPlatform(testCase.platform) == testCase.expected)
    }
}
