import Foundation
import SwiftyJSON

package enum PIFDependency: Hashable {
    case target(String)
    case product(String, package: String)
}

/// Manipulates PIF JSON data
package final class PIFManipulator {
    private var topLevelObject: JSON

    /// Initialize PIFManipulator with JSON data
    /// - Parameters jsonData: JSON data
    package init(jsonData: Data) throws {
        self.topLevelObject = try JSON(data: jsonData)
    }

    /// Update targets in PIF JSON data
    /// - Parameters modifier: Closure to modify Target
    package func updateTargets(_ modifier: (inout Target) -> Void) {
        for index in 0..<topLevelObject.arrayValue.count {
            guard topLevelObject[index]["type"].stringValue == "target", var target = try? Target(from: topLevelObject[index]["contents"]) else {
                continue
            }

            modifier(&target)
            apply(target, to: &topLevelObject[index])
        }
    }

    package func removeHostMacroDependencies(
        _ dependenciesByTarget: [String: Set<PIFDependency>], productDependencies: [PIFDependency: Set<PIFDependency>] = [:]
    ) {
        let targets = topLevelObject.arrayValue.filter { $0["type"].stringValue == "target" }
        for index in 0..<topLevelObject.arrayValue.count where topLevelObject[index]["type"].stringValue == "target" {
            let contents = topLevelObject[index]["contents"]
            let targetName = contents["name"].stringValue
            let guid = contents["guid"].stringValue
            let hostDependencies: Set<PIFDependency>
            if let product = productDependencies.first(where: { Self.guidMatches(guid, dependency: $0.key) }) {
                hostDependencies = product.value
            } else if !guid.hasPrefix("PACKAGE-PRODUCT:"), let dependencies = dependenciesByTarget[targetName] {
                hostDependencies = dependencies
            } else {
                continue
            }

            let guids = Set(targets.compactMap { candidate -> String? in
                let candidateName = candidate["contents"]["name"].stringValue
                let candidateGUID = candidate["contents"]["guid"].stringValue
                guard hostDependencies.contains(where: { dependency in
                    switch dependency {
                    case .target(let name):
                        candidateName == name && !candidateGUID.hasPrefix("PACKAGE-PRODUCT:")
                    case .product:
                        Self.guidMatches(candidateGUID, dependency: dependency)
                    }
                }) else { return nil }
                return candidateGUID
            })
            func isHostReference(_ guid: String) -> Bool {
                guids.contains(guid) || hostDependencies.contains {
                    Self.guidMatches(guid, dependency: $0)
                }
            }
            if let dependencies = contents["dependencies"].array {
                topLevelObject[index]["contents"]["dependencies"].arrayObject = dependencies
                    .filter { !isHostReference($0["guid"].stringValue) }.map(\.object)
            }
            if let phases = contents["buildPhases"].array {
                var updated = phases
                for phaseIndex in updated.indices {
                    guard let files = updated[phaseIndex]["buildFiles"].array else { continue }
                    updated[phaseIndex]["buildFiles"].arrayObject = files
                        .filter { !isHostReference($0["targetReference"].stringValue) }.map(\.object)
                }
                topLevelObject[index]["contents"]["buildPhases"].arrayObject = updated.map(\.object)
            }
        }
    }

    // Removes the dynamic variants that `dump-pif --build-system swiftbuild` emits for each library target.
    // A dynamic variant has the same name as its static target, so `swbuild build --target <name>` fails with
    // "Found multiple targets named '<name>'". Scipio converts the static target into a framework itself,
    // and no other target depends on the variants.
    package func removeDynamicTargetVariants() {
        let targets = topLevelObject.arrayValue.filter { $0["type"].stringValue == "target" }
        let variantGUIDs = Set(targets.compactMap { $0["contents"]["dynamicTargetVariantGuid"].string })
        guard !variantGUIDs.isEmpty else { return }
        let variantSignatures = Set(
            targets.filter { variantGUIDs.contains($0["contents"]["guid"].stringValue) }.map { $0["signature"].stringValue }
        )

        var objects = topLevelObject.arrayValue.filter { !variantSignatures.contains($0["signature"].stringValue) }
        for index in objects.indices {
            switch objects[index]["type"].stringValue {
            case "target":
                objects[index]["contents"].dictionaryObject?.removeValue(forKey: "dynamicTargetVariantGuid")
            case "project":
                objects[index]["contents"]["targets"].arrayObject = objects[index]["contents"]["targets"].arrayValue
                    .filter { !variantSignatures.contains($0.stringValue) }.map(\.object)
            default:
                break
            }
        }
        topLevelObject = JSON(objects.map(\.object))
    }

    // `swbuild build --target <name>` selects a target by name. A product target can have the name of a module,
    // such as `Foo-product` for a product `Foo` and a module `Foo-product`. Such a product target is renamed to its GUID.
    package func renameProductTargetsSharingModuleNames() {
        let targets = topLevelObject.arrayValue.filter { $0["type"].stringValue == "target" }
        let moduleNames = Set(
            targets.filter { $0["contents"]["guid"].stringValue.hasPrefix("PACKAGE-TARGET:") }.map { $0["contents"]["name"].stringValue }
        )
        for index in 0..<topLevelObject.arrayValue.count where topLevelObject[index]["type"].stringValue == "target" {
            let contents = topLevelObject[index]["contents"]
            let guid = contents["guid"].stringValue
            guard guid.hasPrefix("PACKAGE-PRODUCT:"), moduleNames.contains(contents["name"].stringValue) else { continue }
            topLevelObject[index]["contents"]["name"].string = guid
        }
    }

    private static func guidMatches(_ guid: String, dependency: PIFDependency) -> Bool {
        let prefix = switch dependency {
        case .target(let name): "PACKAGE-TARGET:\(name)"
        case .product(let name, _): "PACKAGE-PRODUCT:\(name)"
        }
        if guid == prefix || guid.hasPrefix("\(prefix)@") {
            return true
        }
        // `dump-pif --build-system swiftbuild` qualifies product GUIDs by package:
        // `PACKAGE-PRODUCT:<package identity>_<product name>.<product name>`.
        if case .product(let name, let package) = dependency {
            return guid == "PACKAGE-PRODUCT:\(package)_\(name).\(name)"
        }
        return false
    }

    /// Dump manipulating JSON data
    /// - Returns: JSON data
    package func dump() throws -> Data {
        try topLevelObject.rawData(options: [.prettyPrinted])
    }

    /// Apply target to JSON object
    /// Currently, Target is a subset of an actual PIF target. So, we have to apply only the properties that are present in the Target.
    /// - Parameters target: Target to apply
    /// - Parameters pifObject: JSON object to apply the target to
    private func apply(_ target: Target, to pifObject: inout JSON) {
        pifObject["contents"]["name"].string = target.name
        pifObject["contents"]["productTypeIdentifier"].string = target.productType?.rawValue

        let jsonEncoder = JSONEncoder()
        pifObject["contents"]["buildConfigurations"].arrayObject = target.buildConfigurations.compactMap { try? $0.toJSON(using: jsonEncoder) }
    }
}

extension BuildConfiguration {
    fileprivate func toJSON(using encoder: JSONEncoder = JSONEncoder()) throws -> JSON {
        let data = try encoder.encode(self)
        return try JSON(data: data)
    }
}
