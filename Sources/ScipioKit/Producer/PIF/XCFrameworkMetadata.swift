import Foundation

/// The entries in an XCFramework's Info.plist needed to identify a framework for an SDK.
struct XCFrameworkMetadata {
    /// A library entry in the XCFramework.
    struct Library {
        let libraryPath: String
        let platform: String
        let variant: String?

        enum CodingKeys: String, CodingKey {
            case libraryPath = "LibraryPath"
            case platform = "SupportedPlatform"
            case variant = "SupportedPlatformVariant"
        }
    }

    let libraries: [Library]

    enum CodingKeys: String, CodingKey {
        case libraries = "AvailableLibraries"
    }

    /// The framework name for an SDK, or nil if its entries are missing, are not frameworks, or have different names.
    func frameworkName(for sdk: SDK) -> String? {
        // XCFramework metadata uses iOS for Mac Catalyst and xros for visionOS.
        let platform = switch sdk {
        case .macCatalyst: "ios"
        case .visionOS, .visionOSSimulator: "xros"
        default: sdk.platformName
        }
        let variant: String? = switch sdk {
        case .macCatalyst: "maccatalyst"
        case .iOSSimulator, .tvOSSimulator, .watchOSSimulator, .visionOSSimulator: "simulator"
        case .macOS, .iOS, .tvOS, .watchOS, .visionOS: nil
        }

        let matches = libraries.filter { $0.platform == platform && $0.variant == variant }
        let paths = matches.map { URL(filePath: $0.libraryPath) }
        guard !paths.isEmpty, paths.allSatisfy({ $0.pathExtension == "framework" }) else { return nil }
        let names = Set(paths.map { $0.deletingPathExtension().lastPathComponent })
        guard names.count == 1, let name = names.first, !name.isEmpty else { return nil }
        return name
    }
}

extension XCFrameworkMetadata: Decodable {}
extension XCFrameworkMetadata.Library: Decodable {}
