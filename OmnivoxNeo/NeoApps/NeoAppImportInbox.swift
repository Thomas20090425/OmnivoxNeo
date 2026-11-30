import Combine
import Foundation
import UniformTypeIdentifiers

struct NeoAppIncomingDocument: Identifiable {
    let id: UUID
    let url: URL
    let type: UTType
    var name: String { url.lastPathComponent }
}

/// Unassigned imports survive launch/sign-in. A destination profile is chosen
/// only by the unlocked host, never by a URL or the sharing application.
@MainActor
final class NeoAppImportInbox: ObservableObject {
    static let shared = NeoAppImportInbox()
    @Published private(set) var pending: [NeoAppIncomingDocument] = []
    @Published var errorMessage: String?
    private let root: URL

    private init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NeoAppImportInbox", isDirectory: true)
        reload()
    }

    func receive(_ url: URL) {
        do { try stage(url) } catch { errorMessage = error.localizedDescription }
    }

    func collectSharedFiles() {
        #if os(iOS)
        do {
            for url in try NeoAppSharedInbox.pendingFiles() {
                do {
                    // A permanently invalid handoff must not block later files.
                    if try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == 0 {
                        try NeoAppSharedInbox.remove(url)
                        throw failure("Files must be smaller than 100 MB and cannot be empty.")
                    }
                    try stage(url)
                    try NeoAppSharedInbox.remove(url)
                } catch { errorMessage = error.localizedDescription }
            }
        } catch NeoAppSharedInbox.InboxError.unavailable {
            // A passive foreground scan has no import to report yet. The share
            // extension reports unavailable storage when a person uses Share.
        } catch { errorMessage = error.localizedDescription }
        #endif
    }

    func discard(_ item: NeoAppIncomingDocument) {
        do {
            let directory = item.url.deletingLastPathComponent().standardizedFileURL
            guard pending.contains(where: { $0.id == item.id && $0.url == item.url }),
                  directory.lastPathComponent == item.id.uuidString,
                  directory.deletingLastPathComponent() == root.standardizedFileURL else {
                throw failure("The document could not be opened. Try importing it again.")
            }
            try FileManager.default.removeItem(at: item.url.deletingLastPathComponent())
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func stage(_ url: URL) throws {
        guard url.isFileURL else { throw failure("Choose a PDF or text file.") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { source in
            do {
                let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentTypeKey])
                let type = values.contentType ?? UTType(filenameExtension: source.pathExtension)
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let type, type.conforms(to: .pdf) || type.conforms(to: .plainText) else {
                    throw failure("Choose a PDF or text file.")
                }
                guard let count = values.fileSize, count > 0, count <= 100 * 1024 * 1024 else {
                    throw failure("Files must be smaller than 100 MB and cannot be empty.")
                }
                guard pending.count < 20 else { throw failure("Finish or discard your pending imports first.") }
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let id = UUID()
                let temporary = root.appendingPathComponent(".\(id.uuidString).partial", isDirectory: true)
                let destination = root.appendingPathComponent(id.uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
                do {
                    try FileManager.default.copyItem(at: source, to: temporary.appendingPathComponent(source.lastPathComponent))
                    try FileManager.default.moveItem(at: temporary, to: destination)
                } catch {
                    try? FileManager.default.removeItem(at: temporary)
                    throw error
                }
            } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError as NSError? { throw error }
        reload()
    }

    private func reload() {
        let directories = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        pending = directories.compactMap { directory in
            guard let id = UUID(uuidString: directory.lastPathComponent),
                  let file = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentTypeKey], options: []).first,
                  let type = (try? file.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: file.pathExtension) else { return nil }
            return NeoAppIncomingDocument(id: id, url: file, type: type)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private func failure(_ key: String) -> NeoAppFailure { NeoAppFailure(message: NeoAppStrings.text(key)) }
}
