import CacheStorage
import Foundation
import Testing
@testable import ScipioKitCore

struct ResolvedPackagesCodingTests {
    @Test("A deeply shared graph round-trips without duplicating its modules")
    func roundTrip() throws {
        // Encoding this graph directly would write about 2^40 modules.
        let original = [try ResolvedGraphFixtures.diamondChainPackage(depth: 40)]

        let data = try ResolvedPackagesEncoder().encode(original)
        let restored = try ResolvedPackagesDecoder().decode(data)

        #expect(data.count < 1_000_000)
        #expect(restored == original)
        #expect(try ResolvedPackagesEncoder().encode(restored) == data)
    }

    @Test("Unsupported data is rejected", arguments: [
        "broken",
        "[]",
        #"{"formatVersion": 99, "modules": [], "products": [], "packages": []}"#,
    ])
    func rejectsUnsupportedData(json: String) {
        #expect(throws: (any Error).self) {
            try ResolvedPackagesDecoder().decode(Data(json.utf8))
        }
    }
}
