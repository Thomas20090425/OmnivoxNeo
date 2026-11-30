import Foundation
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Only the compiled registry may supply manifests. An identifier is stable
/// across releases because it is also the module's storage namespace.
struct NeoAppManifest: Identifiable, Hashable {
    let id: String
    let nameKey: String
    let summaryKey: String
    let symbolName: String
    /// A square image asset; the launcher applies its icon mask at display time.
    let iconAssetName: String?
    let devices: Set<NeoAppDevice>
    let capabilities: Set<NeoAppCapability>
    let importedTypeIdentifiers: [String]
    let permissionReasonKeys: [NeoAppCapability: String]

    init(id: String, nameKey: String, summaryKey: String, symbolName: String,
         devices: Set<NeoAppDevice>, capabilities: Set<NeoAppCapability>,
         importedTypeIdentifiers: [String], permissionReasonKeys: [NeoAppCapability: String] = [:],
         iconAssetName: String? = nil) {
        self.id = id
        self.nameKey = nameKey
        self.summaryKey = summaryKey
        self.symbolName = symbolName
        self.iconAssetName = iconAssetName
        self.devices = devices
        self.capabilities = capabilities
        self.importedTypeIdentifiers = importedTypeIdentifiers
        self.permissionReasonKeys = permissionReasonKeys
    }

    @MainActor var name: String { NeoAppStrings.text(nameKey) }
    @MainActor var summary: String { NeoAppStrings.text(summaryKey) }

    @MainActor var supportsCurrentDevice: Bool {
        NeoAppDevice.current.map { devices.contains($0) } ?? false
    }

    func supportsImport(of type: UTType) -> Bool {
        capabilities.contains(.documentImport) && importedTypeIdentifiers.contains {
            guard let accepted = UTType($0) else { return false }
            return type.conforms(to: accepted)
        }
    }
}

enum NeoAppDevice: String, Codable, CaseIterable, Hashable, Sendable {
    case iPhone, iPad, mac

    /// A foldable phone remains an iPhone, including on its open display.
    @MainActor static var current: NeoAppDevice? {
        #if os(macOS) || targetEnvironment(macCatalyst)
        return .mac
        #elseif canImport(UIKit)
        switch UIDevice.current.userInterfaceIdiom {
        case .phone: return .iPhone
        case .pad: return .iPad
        case .mac: return .mac
        default: return nil
        }
        #else
        return nil
        #endif
    }
}

enum NeoAppCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case documentImport, camera, microphone, photoLibrary

    @MainActor var title: String {
        switch self {
        case .documentImport: NeoAppStrings.text("Import Documents")
        case .camera: NeoAppStrings.text("Camera")
        case .microphone: NeoAppStrings.text("Microphone")
        case .photoLibrary: NeoAppStrings.text("Photo Library")
        }
    }
}

@MainActor
enum NeoAppStrings {
    static func text(_ key: String) -> String {
        NSLocalizedString(key, tableName: "NeoApps", bundle: AppLanguageStore.shared.bundle, comment: "")
    }
}

/// Resolve localized messages at the throw site; Error can be read off actor.
struct NeoAppFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
