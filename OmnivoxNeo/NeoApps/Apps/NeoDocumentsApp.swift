import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// A bundled module: all document access goes through its profile/app context.
struct NeoDocumentsApp: View {
    @ObservedObject var context: NeoAppContext
    @State private var documents: [NeoAppDocument] = []
    @State private var isImporting = false
    @State private var pendingDeletion: NeoAppDocument?
    @State private var error: String?

    var body: some View {
        Group {
            if documents.isEmpty {
                ContentUnavailableView {
                    Label { Text("Your Documents", tableName: "NeoApps") } icon: { Image(systemName: "doc.richtext") }
                } description: {
                    Text("Import a PDF or text file to keep it in this account.", tableName: "NeoApps")
                } actions: {
                    Button(NeoAppStrings.text("Import Document")) { beginImport() }
                        .buttonStyle(NeoControlStyle(emphasis: .primary))
                }
            } else {
                NeoList {
                    ForEach(documents) { document in
                        NeoNavigationLink(value: document) {
                            HStack(spacing: 12) {
                                Image(systemName: document.contentTypeIdentifier == UTType.pdf.identifier ? "doc.richtext" : "doc.text")
                                    .font(.title2)
                                    .foregroundStyle(Neo.accent)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(document.name)
                                        .font(.body.weight(.medium))
                                        .lineLimit(2)
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(document.byteCount), countStyle: .file))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 5)
                        }
                        .neoFileDrag(try? context.storage.documentURL(for: document))
                        .accessibilityAction(named: Text("Delete")) { pendingDeletion = document }
                        .neoContextMenu {
                            if let url = try? context.storage.documentURL(for: document) {
                                ShareLink(item: url) {
                                    Label { Text("Share", tableName: "NeoApps") } icon: { Image(systemName: "square.and.arrow.up") }
                                }
                            }
                            Button(role: .destructive) { pendingDeletion = document } label: {
                                Label { Text("Delete", tableName: "NeoApps") } icon: { Image(systemName: "trash") }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .background(NeoBackground())
        .neoNavigationTitle(context.manifest.name)
        .neoNavigationDestination(for: NeoAppDocument.self) { document in
            NeoDocumentReader(document: document, storage: context.storage)
        }
        .neoToolbar {
            NeoToolbarItem(placement: .primaryAction) {
                Button(action: beginImport) {
                    Label { Text("Import Document", tableName: "NeoApps") } icon: { Image(systemName: "plus") }
                }
            }
        }
        .neoFileDrop(allowedContentTypes: [.pdf, .plainText]) { files in
            do { for url in files { _ = try context.importDocument(from: url) }; reload() }
            catch { self.error = error.localizedDescription; reload() }
        }
        .neoCommands([NeoCommand(id: "documents.import", title: NeoAppStrings.text("Import Document"), key: "o", isEnabled: !isImporting) { beginImport() }])
        .onAppear(perform: reload)
        .onChange(of: context.documentRevision) { _, _ in reload() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf, .plainText], allowsMultipleSelection: true) { result in
            do {
                for url in try result.get() {
                    _ = try context.importDocument(from: url)
                }
                reload()
            } catch {
                if (error as? CocoaError)?.code == .userCancelled { return }
                self.error = error.localizedDescription
                reload()
            }
        }
        .neoConfirmationDialog(NeoAppStrings.text("Delete Document?"), isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button(NeoAppStrings.text("Delete"), role: .destructive) {
                guard let document = pendingDeletion else { return }
                do {
                    try context.storage.deleteDocument(document.id)
                    reload()
                } catch { self.error = error.localizedDescription }
                pendingDeletion = nil
            }
            Button(NeoAppStrings.text("Cancel"), role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("This removes the copy saved in Neo Documents. The original file stays where you imported it from.", tableName: "NeoApps")
        }
        .neoAlert(NeoAppStrings.text("Document Unavailable"), isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button(NeoAppStrings.text("OK"), role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func beginImport() {
        isImporting = true
    }

    private func reload() {
        do { documents = try context.storage.listDocuments() }
        catch { self.error = error.localizedDescription }
    }
}

private struct NeoDocumentReader: View {
    let document: NeoAppDocument
    let storage: NeoAppStorage
    @State private var pdf: PDFDocument?
    @State private var text: String?
    @State private var error: String?
    @State private var query = ""
    @State private var loaded = false

    var body: some View {
        Group {
            if let pdf {
                VStack(spacing: 0) {
                    NeoSearchField(text: $query, prompt: Text("Search Document", tableName: "NeoApps")).padding(12)
                    NeoPDFCanvas(document: pdf, query: query)
                }
            } else if let text {
                ScrollView {
                    Text(text)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            } else if let error {
                ContentUnavailableView {
                    Label { Text("Document Unavailable", tableName: "NeoApps") } icon: { Image(systemName: "doc.badge.ellipsis") }
                } description: { Text(error) }
            } else {
                ProgressView()
            }
        }
        .background(NeoBackground())
        .neoNavigationTitle(document.name)
        #if os(iOS)
        .neoNavigationBarTitleDisplayMode(.inline)
        #endif
        .neoToolbar {
            if let url = try? storage.documentURL(for: document) {
                NeoToolbarItem(placement: .primaryAction) {
                    ShareLink(item: url) {
                        Label { Text("Share", tableName: "NeoApps") } icon: { Image(systemName: "square.and.arrow.up") }
                    }
                }
            }
        }
        .task {
            guard !loaded else { return }
            loaded = true
            do {
                let url = try storage.documentURL(for: document)
                if document.contentTypeIdentifier == UTType.pdf.identifier {
                    guard let opened = PDFDocument(url: url) else { throw CocoaError(.fileReadCorruptFile) }
                    pdf = opened
                } else {
                    text = try String(contentsOf: url, encoding: .utf8)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct NeoPDFCanvas: PlatformViewRepresentable {
    let document: PDFDocument
    let query: String

    #if canImport(UIKit)
    func makeUIView(context: Context) -> PDFView { makeView() }
    func updateUIView(_ view: PDFView, context: Context) { update(view, coordinator: context.coordinator) }
    #else
    func makeNSView(context: Context) -> PDFView { makeView() }
    func updateNSView(_ view: PDFView, context: Context) { update(view, coordinator: context.coordinator) }
    #endif

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func makeView() -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        return view
    }

    private func update(_ view: PDFView, coordinator: Coordinator) {
        guard coordinator.query != query else { return }
        coordinator.query = query
        let matches = query.isEmpty ? [] : document.findString(query, withOptions: [.caseInsensitive])
        for match in matches { match.color = .systemYellow.withAlphaComponent(0.4) }
        view.highlightedSelections = matches.isEmpty ? nil : matches
        if let first = matches.first { view.go(to: first) }
    }

    final class Coordinator {
        var query = ""
    }
}
