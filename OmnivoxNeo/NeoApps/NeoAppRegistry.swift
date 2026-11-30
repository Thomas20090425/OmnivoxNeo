import SwiftUI
import UniformTypeIdentifiers

/// The only executable entry points. Incoming files and remote data cannot
/// register code. Add a reviewed, compiled module here and ship a host update.
@MainActor
struct NeoAppRegistration: Identifiable {
    let manifest: NeoAppManifest
    let makeRoot: (NeoAppContext) -> AnyView
    var id: String { manifest.id }
}

@MainActor
enum NeoAppRegistry {
    static let all: [NeoAppRegistration] = {
        var apps: [NeoAppRegistration] = [
        NeoAppRegistration(
            manifest: NeoAppManifest(
                id: "neo.documents", nameKey: "Neo Documents",
                summaryKey: "Your PDFs and text files, kept with this account.",
                symbolName: "doc.richtext", devices: [.iPhone, .iPad, .mac],
                capabilities: [.documentImport],
                importedTypeIdentifiers: [UTType.pdf.identifier, UTType.plainText.identifier]
            ),
            makeRoot: { AnyView(NeoDocumentsApp(context: $0)) }
        ),
        NeoAppRegistration(
            manifest: NeoAppManifest(
                id: "neo.focus", nameKey: "Neo Focus",
                summaryKey: "A quiet timer for your next study session.",
                symbolName: "timer", devices: [.iPhone, .iPad, .mac],
                capabilities: [], importedTypeIdentifiers: []
            ),
            makeRoot: { AnyView(NeoFocusApp(context: $0)) }
        )
        ]
        #if os(iOS)
        apps.insert(
            NeoAppRegistration(
                manifest: NeoAppManifest(
                    id: "neo.notes", nameKey: "Neo Notes",
                    summaryKey: "Write, connect and calculate in your own space.",
                    symbolName: "book.pages", devices: [.iPhone, .iPad],
                    capabilities: [.documentImport, .microphone],
                    importedTypeIdentifiers: [UTType.pdf.identifier, UTType.plainText.identifier],
                    permissionReasonKeys: [.microphone: "Record audio alongside your notes."],
                    iconAssetName: "NeoNotesIcon"
                ),
                makeRoot: { AnyView(NeoNotesHostApp(context: $0)) }
            ),
            at: 0
        )
        #endif
        return apps
    }()
}
