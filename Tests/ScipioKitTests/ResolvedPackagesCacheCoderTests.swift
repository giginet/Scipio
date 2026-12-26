import CacheStorage
import Foundation
import Testing
@testable import ScipioKitCore

struct ResolvedPackagesCacheCoderTests {
    @Test("A deeply shared graph round-trips without duplicating its modules")
    func roundTrip() throws {
        // Encoding this graph directly would write about 2^40 modules.
        let original = [try ResolvedGraphFixtures.diamondChainPackage(depth: 40)]

        let data = try ResolvedPackagesCacheCoder.encode(original)
        let restored = try ResolvedPackagesCacheCoder.decode(data)

        #expect(data.count < 1_000_000)
        #expect(restored == original)
        #expect(try ResolvedPackagesCacheCoder.encode(restored) == data)
    }

    @Test("Unsupported data is rejected", arguments: [
        "broken",
        "[]",
        #"{"formatVersion": 99, "modules": [], "products": [], "packages": []}"#,
    ])
    func rejectsUnsupportedData(json: String) {
        #expect(throws: (any Error).self) {
            try ResolvedPackagesCacheCoder.decode(Data(json.utf8))
        }
    }
}
