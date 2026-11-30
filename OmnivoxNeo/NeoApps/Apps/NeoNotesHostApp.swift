#if os(iOS)
import SwiftUI
import Combine

/// Adapts the notebook's explicit audio lifetime to the host's profile-scoped
/// broker. Native speech consent follows the updated module's explicit actions;
/// optional model files stay in this profile/app's durable storage.
struct NeoNotesHostApp: View {
    @ObservedObject var context: NeoAppContext
    @StateObject private var bridge: NeoNotesHostBridge

    init(context: NeoAppContext) {
        self.context = context
        _bridge = StateObject(wrappedValue: NeoNotesHostBridge(context: context))
    }

    var body: some View {
        NeoNotesApp(context: context, runtime: bridge.runtime)
            .onAppear { bridge.connect() }
            .onDisappear { bridge.disconnect() }
    }
}

@MainActor
private final class NeoNotesHostBridge: ObservableObject {
    let runtime: NeoNotesRuntime
    private weak var context: NeoAppContext?
    private var observerID: UUID?

    init(context: NeoAppContext) {
        self.context = context
        let runtime = NeoNotesRuntime(microphoneConsentIsCurrent: { [weak context] in
            context?.isGranted(.microphone) == true
        })
        runtime.whisperModelDirectory = { [weak context] in
            guard let context else { throw CancellationError() }
            return try context.storage.privateDirectory(named: "speech-models", excludedFromBackup: true)
        }
        runtime.removeStoredAsset = { [weak context] name in
            guard let context else { throw CancellationError() }
            try context.storage.removeData(named: name)
        }
        runtime.configureDefaults(context: context)
        self.runtime = runtime
        connect()
    }

    func connect() {
        guard observerID == nil, let context else { return }
        observerID = context.observeLifecycle { [weak runtime] event in
            guard let runtime else { return }
            switch event {
            case .capabilityRevoked(.microphone): runtime.revokeMicrophone()
            case .closing:
                runtime.revokeMicrophone()
                runtime.revokeTranscription()
                runtime.revokeModelDownloads()
            default: break
            }
        }
    }

    func disconnect() {
        runtime.revokeMicrophone()
        runtime.revokeTranscription()
        runtime.revokeModelDownloads()
        if let observerID { context?.removeLifecycleObserver(observerID) }
        observerID = nil
    }
}
#endif
