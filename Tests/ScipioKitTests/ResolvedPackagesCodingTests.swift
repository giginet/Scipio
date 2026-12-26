import CacheStorage
import Foundation
import Testing
@testable import ScipioKitCore

struct ResolvedPackagesCodingTests {
    @Test("Resolved packages round-trip in the snapshot format")
    func roundTrip() throws {
        let original = [try ResolvedGraphFixtures.diamondChainPackage(depth: 8)]

        let data = try ResolvedPackagesEncoder().encode(original)
        let snapshot = try JSONDecoder().decode(ResolvedPackagesSnapshot.self, from: data)

        #expect(snapshot == ResolvedPackagesSnapshot(resolvedPackages: original))
        #expect(try ResolvedPackagesDecoder().decode(data) == original)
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
