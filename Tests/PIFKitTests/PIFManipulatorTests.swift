import Foundation
import Testing
@testable import PIFKit

@Suite
struct PIFManipulatorTests {
    @Test
    func canUpdateProductTypes() throws {
        let jsonData = try FixtureLoader.load(named: "SimplePackage.pif")
        let manipulator = try PIFManipulator(jsonData: jsonData)

        var detectedTargets: [String] = []
        manipulator.updateTargets { target in
            detectedTargets.append(target.name)

            target.productType = .application
        }

        let dumpedData = try manipulator.dump()
        let dumpedString = try #require(String(data: dumpedData, encoding: .utf8))

        #expect(dumpedString.contains("product-type.application"))
        #expect(detectedTargets.count == 5)
    }

    @Test
    func canUpdateBuildConfiguration() throws {
        let jsonData = try FixtureLoader.load(named: "SimplePackage.pif")
        let fixtureString = try #require(String(data: jsonData, encoding: .utf8))
        let manipulator = try PIFManipulator(jsonData: jsonData)

        #expect(!fixtureString.contains("MY_VALUE"))

        manipulator.updateTargets { target in
            target.buildConfigurations[0].buildSettings["MY_VALUE"] = "YES"
            target.buildConfigurations[1].buildSettings["MY_VALUE"] = "YES"
        }

        let dumpedData = try manipulator.dump()
        let dumpedString = try #require(String(data: dumpedData, encoding: .utf8))

        #expect(dumpedString.contains("MY_VALUE"))
    }

    @Test
    func removesDynamicTargetVariants() throws {
        let input = """
        [
          {"type":"project","signature":"project","contents":{"targets":["static","dynamic"]}},
          {"type":"target","signature":"static","contents":{"name":"Foo","guid":"PACKAGE-TARGET:Foo",
            "dynamicTargetVariantGuid":"PACKAGE-TARGET:Foo-dynamic"}},
          {"type":"target","signature":"dynamic","contents":{"name":"Foo","guid":"PACKAGE-TARGET:Foo-dynamic"}}
        ]
        """
        let expected = """
        [
          {"type":"project","signature":"project","contents":{"targets":["static"]}},
          {"type":"target","signature":"static","contents":{"name":"Foo","guid":"PACKAGE-TARGET:Foo"}}
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))

        manipulator.removeDynamicTargetVariants()

        let output = try JSONSerialization.jsonObject(with: manipulator.dump()) as? NSArray
        #expect(try output == JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSArray)
    }

    @Test
    func renamesProductTargetsSharingModuleNames() throws {
        let input = """
        [
          {"type":"target","contents":{"name":"Foo-product","guid":"PACKAGE-PRODUCT:dep_Foo.Foo"}},
          {"type":"target","contents":{"name":"Foo-product","guid":"PACKAGE-TARGET:Foo-product"}},
          {"type":"target","contents":{"name":"Bar-product","guid":"PACKAGE-PRODUCT:dep_Bar.Bar"}}
        ]
        """
        let expected = """
        [
          {"type":"target","contents":{"name":"PACKAGE-PRODUCT:dep_Foo.Foo","guid":"PACKAGE-PRODUCT:dep_Foo.Foo"}},
          {"type":"target","contents":{"name":"Foo-product","guid":"PACKAGE-TARGET:Foo-product"}},
          {"type":"target","contents":{"name":"Bar-product","guid":"PACKAGE-PRODUCT:dep_Bar.Bar"}}
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))

        manipulator.renameProductTargetsSharingModuleNames()

        let output = try JSONSerialization.jsonObject(with: manipulator.dump()) as? NSArray
        #expect(try output == JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSArray)
    }
}
