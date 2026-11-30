import AVFoundation
import Combine
import Foundation
import Photos
import UniformTypeIdentifiers

struct NeoAppPermissionRequest: Identifiable {
    let id = UUID()
    let capability: NeoAppCapability
    let appName: String
    let reason: String
}

enum NeoAppLifecycleEvent {
    case capabilityRevoked(NeoAppCapability)
    case closing
}

/// Host-owned services handed to a trusted module. Profile and app identity
/// cannot be changed during a launch. This API enforces cooperative policy;
/// native code shares OmniVox Neo's process and cannot be treated as untrusted.
@MainActor
final class NeoAppContext: ObservableObject {
    let manifest: NeoAppManifest
    let profileID: UUID
    let storage: NeoAppStorage

    @Published private(set) var pendingPermission: NeoAppPermissionRequest?
    @Published private(set) var documentRevision = 0
    @Published private(set) var grantedCapabilities: Set<NeoAppCapability>

    private var permissionContinuation: CheckedContinuation<Bool, Never>?
    private var isRequestingPermission = false
    private var isClosed = false
    private var lifecycleObservers: [UUID: (NeoAppLifecycleEvent) -> Void] = [:]
    private static let permissionFile = "host-capability-grants.json"

    init(manifest: NeoAppManifest, profileID: UUID) throws {
        guard manifest.supportsCurrentDevice else {
            throw NeoAppFailure(message: NeoAppStrings.text("This Neo app is not available on this device."))
        }
        self.manifest = manifest
        self.profileID = profileID
        let scopedStorage = try NeoAppStorage(profileID: profileID, appID: manifest.id)
        storage = scopedStorage
        if let data = try scopedStorage.readData(named: Self.permissionFile) {
            // A corrupt permission record fails closed; it never grants access.
            let saved = (try? JSONDecoder().decode(Set<NeoAppCapability>.self, from: data)) ?? []
            grantedCapabilities = saved.intersection(manifest.capabilities)
        } else {
            grantedCapabilities = []
        }
    }

    /// The host calls this only after the person selects a file and destination.
    /// That explicit selection is consent; Files needs no broad library grant.
    @discardableResult
    func importDocument(from url: URL) throws -> NeoAppDocument {
        try requireDeclared(.documentImport)
        let accepted = manifest.importedTypeIdentifiers.compactMap { UTType($0) }
        let document = try storage.importDocument(from: url, allowedTypes: accepted)
        documentRevision += 1
        return document
    }

    /// Prompts for this Neo app first, then asks iOS only when the feature is
    /// actually used. iOS authorization is host-wide; this consent is scoped
    /// separately to the module and active profile.
    func request(_ capability: NeoAppCapability) async throws -> Bool {
        try requireDeclared(capability)
        if capability == .documentImport { return true }
        guard !isRequestingPermission else {
            throw NeoAppFailure(message: NeoAppStrings.text("Finish the current permission request first."))
        }
        isRequestingPermission = true
        defer { isRequestingPermission = false }
        guard let reasonKey = manifest.permissionReasonKeys[capability], !reasonKey.isEmpty else {
            throw NeoAppFailure(message: NeoAppStrings.text("This Neo app has not explained why it needs this permission."))
        }
        guard Self.hasUsageDescription(for: capability) else {
            throw NeoAppFailure(message: NeoAppStrings.text("This feature has not been configured in OmniVox Neo."))
        }
        if !grantedCapabilities.contains(capability) {
            let approved = await withCheckedContinuation { continuation in
                permissionContinuation = continuation
                pendingPermission = NeoAppPermissionRequest(capability: capability,
                    appName: manifest.name, reason: NeoAppStrings.text(reasonKey))
            }
            guard approved, !isClosed, !Task.isCancelled else { return false }
        }
        let authorized = await Self.requestSystemAuthorization(for: capability)
        guard authorized, !isClosed, !Task.isCancelled else { return false }
        grantedCapabilities.insert(capability)
        try saveGrants()
        return true
    }

    func resolvePermission(allow: Bool) {
        let continuation = permissionContinuation
        permissionContinuation = nil
        pendingPermission = nil
        continuation?.resume(returning: allow)
    }

    func cancelPendingPermission() { resolvePermission(allow: false) }

    /// Call when the module closes or its profile changes.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        cancelPendingPermission()
        for observer in Array(lifecycleObservers.values) { observer(.closing) }
        lifecycleObservers.removeAll()
    }

    func revoke(_ capability: NeoAppCapability) throws {
        grantedCapabilities.remove(capability)
        // Stop protected work synchronously, even if persisting the decision
        // fails. A timer or a later SwiftUI redraw is too late for capture.
        for observer in Array(lifecycleObservers.values) { observer(.capabilityRevoked(capability)) }
        try saveGrants()
    }

    @discardableResult
    func observeLifecycle(_ observer: @escaping (NeoAppLifecycleEvent) -> Void) -> UUID {
        let id = UUID()
        if isClosed { observer(.closing) }
        else { lifecycleObservers[id] = observer }
        return id
    }

    func removeLifecycleObserver(_ id: UUID) {
        lifecycleObservers[id] = nil
    }

    func isGranted(_ capability: NeoAppCapability) -> Bool {
        guard !isClosed, manifest.capabilities.contains(capability) else { return false }
        if capability == .documentImport { return true }
        guard grantedCapabilities.contains(capability) else { return false }
        switch capability {
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .photoLibrary:
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            return status == .authorized || status == .limited
        case .documentImport: return true
        }
    }

    private func requireDeclared(_ capability: NeoAppCapability) throws {
        guard !isClosed else {
            throw NeoAppFailure(message: NeoAppStrings.text("Open this Neo app again to continue."))
        }
        guard manifest.capabilities.contains(capability) else {
            throw NeoAppFailure(message: NeoAppStrings.text("This Neo app has not declared this capability."))
        }
    }

    private func saveGrants() throws {
        try storage.writeData(JSONEncoder().encode(grantedCapabilities), named: Self.permissionFile)
    }

    private static func hasUsageDescription(for capability: NeoAppCapability) -> Bool {
        let key: String
        switch capability {
        case .camera: key = "NSCameraUsageDescription"
        case .microphone: key = "NSMicrophoneUsageDescription"
        case .photoLibrary: key = "NSPhotoLibraryUsageDescription"
        case .documentImport: return true
        }
        return !(Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").isEmpty
    }

    private static func requestSystemAuthorization(for capability: NeoAppCapability) async -> Bool {
        switch capability {
        case .documentImport: return true
        case .camera:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .microphone:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .photoLibrary:
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            return status == .authorized || status == .limited
        }
    }
}
