import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit

@Suite(.serialized)
struct FrameworkModuleMapBinaryIntegrationTests {
    @Test(.temporaryDirectory)
    func staticConsumerLinksFrameworkWithDifferentBinaryTargetName() async throws {
        let fixture = BinaryFrameworkFixture(root: TemporaryDirectory.url)
        try await fixture.create()
        try await fixture.build(frameworkType: .static)

        let framework = try fixture.slice(for: "Consumer").appending(component: "Consumer.framework")
        let moduleMap = try String(contentsOf: framework.appending(components: "Modules", "module.modulemap"), encoding: .utf8)
        #expect(moduleMap.contains("link framework \"Actual\""))
        #expect(!moduleMap.contains("link framework \"Alias\""))
        try await fixture.runConsumer()
    }
}
