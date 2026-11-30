import Foundation
import PDFKit
import UniformTypeIdentifiers

struct NeoAppDocument: Codable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let contentTypeIdentifier: String
    let byteCount: Int64
    let createdAt: Date
    fileprivate let storedFilename: String
}

/// Cooperative isolation for trusted compiled modules, not an OS sandbox.
/// No portal session, credentials, or another module's directory is exposed.
/// Compiled code still shares the host process and must be reviewed as trusted.
@MainActor
final class NeoAppStorage {
    static let maximumImportBytes: Int64 = 100 * 1024 * 1024

    private let directory: URL
    private var documentsDirectory: URL { directory.appendingPathComponent("Documents", isDirectory: true) }
    private var dataDirectory: URL { directory.appendingPathComponent("Data", isDirectory: true) }
    private var indexURL: URL { directory.appendingPathComponent("documents.json") }

    init(profileID: UUID, appID: String) throws {
        guard Self.isValidAppID(appID) else {
            throw NeoAppFailure(message: NeoAppStrings.text("This Neo app has an invalid identifier."))
        }
        directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("profiles", isDirectory: true)
            .appendingPathComponent(profileID.uuidString, isDirectory: true)
            .appendingPathComponent("neo-apps", isDirectory: true)
            .appendingPathComponent(appID, isDirectory: true)
        try FileManager.default.createDirectory(at: documentsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
    }

    static func isValidAppID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 100, !id.contains(".."),
              id.first?.isASCII == true, id.first?.isLetter == true else { return false }
        return id.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "." || $0 == "-") }
    }

    func listDocuments() throws -> [NeoAppDocument] {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return [] }
        return try JSONDecoder().decode([NeoAppDocument].self, from: Data(contentsOf: indexURL))
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Copies a coordinated, security-scoped selection. Never edits the source.
    /// A size cap and content validation also apply to external Open In imports.
    func importDocument(from url: URL, allowedTypes: [UTType]) throws -> NeoAppDocument {
        guard url.isFileURL else {
            throw NeoAppFailure(message: NeoAppStrings.text("Choose a document stored on this device or in Files."))
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var result: Result<NeoAppDocument, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { source in
            result = Result { try self.copyDocument(from: source, allowedTypes: allowedTypes) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else {
            throw NeoAppFailure(message: NeoAppStrings.text("The document could not be opened. Try importing it again."))
        }
        return try result.get()
    }

    func documentURL(for document: NeoAppDocument) throws -> URL {
        // Look up the stored record; callers cannot forge a path in metadata.
        guard let stored = try listDocuments().first(where: { $0.id == document.id }),
              stored.storedFilename == stored.id.uuidString + ".pdf" ||
              stored.storedFilename == stored.id.uuidString + ".txt" else {
            throw NeoAppFailure(message: NeoAppStrings.text("This document is no longer available."))
        }
        let url = documentsDirectory.appendingPathComponent(stored.storedFilename)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw NeoAppFailure(message: NeoAppStrings.text("This document is no longer available."))
        }
        return url
    }

    func deleteDocument(_ id: UUID) throws {
        var documents = try listDocuments()
        guard let document = documents.first(where: { $0.id == id }) else { return }
        let url = try documentURL(for: document)
        // Save the index first; a failed file removal leaves only an orphan,
        // whereas removing the file first could leave a visible broken item.
        documents.removeAll { $0.id == id }
        try saveIndex(documents)
        try FileManager.default.removeItem(at: url)
    }

    func readData(named name: String) throws -> Data? {
        let url = try dataURL(named: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    func writeData(_ data: Data, named name: String) throws {
        try data.write(to: dataURL(named: name), options: .atomic)
    }

    func removeData(named name: String) throws {
        let url = try dataURL(named: name)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    /// Host-provided durable files for native services such as on-device model
    /// caches. The directory remains inside this profile/app's deletion scope.
    func privateDirectory(named name: String, excludedFromBackup: Bool = false) throws -> URL {
        _ = try dataURL(named: name)
        var url = directory.appendingPathComponent("Private", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = excludedFromBackup
        try url.setResourceValues(values)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
        return url
    }

    private func dataURL(named name: String) throws -> URL {
        guard !name.isEmpty, name.count <= 100, name.first != ".", !name.contains(".."),
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }) else {
            throw NeoAppFailure(message: NeoAppStrings.text("This Neo app requested an invalid storage path."))
        }
        return dataDirectory.appendingPathComponent(name)
    }

    private func copyDocument(from source: URL, allowedTypes: [UTType]) throws -> NeoAppDocument {
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentTypeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw NeoAppFailure(message: NeoAppStrings.text("Choose a PDF or plain text file."))
        }
        let size = Int64(values.fileSize ?? 0)
        guard size > 0, size <= Self.maximumImportBytes else {
            throw NeoAppFailure(message: NeoAppStrings.text("Documents must be nonempty and smaller than 100 MB."))
        }
        let type = values.contentType ?? UTType(filenameExtension: source.pathExtension) ?? .data
        guard allowedTypes.contains(where: { type.conforms(to: $0) }),
              type.conforms(to: .pdf) || type.conforms(to: .plainText) else {
            throw NeoAppFailure(message: NeoAppStrings.text("This Neo app cannot import this file type."))
        }
        let id = UUID()
        let filename = id.uuidString + (type.conforms(to: .pdf) ? ".pdf" : ".txt")
        let destination = documentsDirectory.appendingPathComponent(filename)
        try FileManager.default.copyItem(at: source, to: destination)
        do {
            let copiedSize = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard copiedSize > 0, Int64(copiedSize) <= Self.maximumImportBytes else {
                throw NeoAppFailure(message: NeoAppStrings.text("Documents must be nonempty and smaller than 100 MB."))
            }
            if type.conforms(to: .pdf) {
                let handle = try FileHandle(forReadingFrom: destination)
                defer { try? handle.close() }
                guard try handle.read(upToCount: 5) == Data("%PDF-".utf8),
                      let pdf = PDFDocument(url: destination), pdf.pageCount > 0 else {
                    throw NeoAppFailure(message: NeoAppStrings.text("This file is not a valid PDF."))
                }
            } else {
                guard String(data: try Data(contentsOf: destination), encoding: .utf8) != nil else {
                    throw NeoAppFailure(message: NeoAppStrings.text("Text documents must use UTF-8 encoding."))
                }
            }
            let document = NeoAppDocument(id: id, name: source.lastPathComponent,
                contentTypeIdentifier: type.identifier, byteCount: Int64(copiedSize),
                createdAt: Date(), storedFilename: filename)
            var documents = try listDocuments()
            documents.append(document)
            try saveIndex(documents)
            return document
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private func saveIndex(_ documents: [NeoAppDocument]) throws {
        try JSONEncoder().encode(documents).write(to: indexURL, options: .atomic)
    }
}
