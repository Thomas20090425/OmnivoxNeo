import Foundation
import UniformTypeIdentifiers

/// File handoff between the share extension and the unlocked host. This inbox
/// has no profile identity; the host asks which profile/app should own each copy.
enum NeoAppSharedInbox {
    nonisolated static let appGroupID = "group.com.tjokas.OmnivoxNeo"
    nonisolated static let maximumFileSize = 100 * 1024 * 1024

    enum InboxError: LocalizedError {
        case unavailable, unsupportedFile, oversizedFile, invalidFile

        nonisolated var errorDescription: String? {
            let key: String
            switch self {
            case .unavailable: key = "Shared storage is unavailable. Open OmniVox Neo once, then try again."
            case .unsupportedFile: key = "Choose a PDF or plain text file."
            case .oversizedFile: key = "Each file must be smaller than 100 MB."
            case .invalidFile: key = "This file could not be imported. Choose a regular PDF or text file."
            }
            return NSLocalizedString(key, tableName: "NeoAppSharedImportError", comment: "Neo Apps import error")
        }
    }

    /// Called while an item provider's temporary URL is still valid. Copying
    /// happens under file coordination and publishes only after a complete write.
    @discardableResult
    nonisolated static func stage(
        from source: URL,
        contentType suppliedType: UTType? = nil,
        suggestedName: String? = nil
    ) throws -> URL {
        guard source.isFileURL else { throw InboxError.invalidFile }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { readableURL in
            result = Result {
                let values = try readableURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentTypeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { throw InboxError.invalidFile }
                guard let size = values.fileSize, size > 0 else { throw InboxError.invalidFile }
                guard size <= maximumFileSize else { throw InboxError.oversizedFile }
                let type = suppliedType ?? values.contentType ?? UTType(filenameExtension: readableURL.pathExtension)
                let suffix: String
                if type?.conforms(to: .pdf) == true { suffix = "pdf" }
                else if type?.conforms(to: .plainText) == true { suffix = "txt" }
                else { throw InboxError.unsupportedFile }

                let root = try inboxDirectory()
                let identifier = UUID().uuidString
                let partial = root.appendingPathComponent(".\(identifier).partial", isDirectory: true)
                let destination = root.appendingPathComponent(identifier, isDirectory: true)
                let manager = FileManager.default
                try manager.createDirectory(at: partial, withIntermediateDirectories: false)
                do {
                    let name = safeName(suggestedName ?? source.lastPathComponent, extension: suffix)
                    let payload = partial.appendingPathComponent(name, isDirectory: false)
                    guard manager.createFile(atPath: payload.path, contents: nil) else { throw InboxError.invalidFile }
                    let input = try FileHandle(forReadingFrom: readableURL)
                    defer { try? input.close() }
                    let output = try FileHandle(forWritingTo: payload)
                    defer { try? output.close() }
                    var total = 0
                    while let chunk = try input.read(upToCount: 64 * 1024), !chunk.isEmpty {
                        total += chunk.count
                        guard total <= maximumFileSize else { throw InboxError.oversizedFile }
                        try output.write(contentsOf: chunk)
                    }
                    guard total > 0 else { throw InboxError.invalidFile }
                    try output.synchronize()
                    try output.close()
                    #if os(iOS)
                    try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: payload.path)
                    #endif
                    try manager.moveItem(at: partial, to: destination)
                    return destination.appendingPathComponent(name, isDirectory: false)
                } catch {
                    try? manager.removeItem(at: partial)
                    throw error
                }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw InboxError.invalidFile }
        return try result.get()
    }

    /// Only complete, regular payload files from UUID directories are returned.
    /// A crashed or cancelled share can leave a hidden partial write; it is never imported.
    nonisolated static func pendingFiles() throws -> [URL] {
        let root = try inboxDirectory()
        let manager = FileManager.default
        let directories = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        return try directories.sorted { $0.lastPathComponent < $1.lastPathComponent }.flatMap { directory -> [URL] in
            guard UUID(uuidString: directory.lastPathComponent) != nil,
                  try isDirectoryWithoutSymlink(directory) else { return [] }
            return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]).filter { payload in
                guard ["pdf", "txt"].contains(payload.pathExtension.lowercased()),
                      payload.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL,
                      let values = try? payload.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
                return values.isRegularFile == true && values.isSymbolicLink != true
            }
        }
    }

    /// Called only after the host has copied a payload to its own import inbox.
    nonisolated static func remove(_ payload: URL) throws {
        let root = try inboxDirectory()
        let directory = payload.deletingLastPathComponent().standardizedFileURL
        guard payload.isFileURL,
              UUID(uuidString: directory.lastPathComponent) != nil,
              directory.deletingLastPathComponent() == root.standardizedFileURL,
              try isDirectoryWithoutSymlink(directory),
              payload.resolvingSymlinksInPath().deletingLastPathComponent() == directory else {
            throw InboxError.invalidFile
        }
        let values = try payload.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw InboxError.invalidFile }
        try FileManager.default.removeItem(at: directory)
    }

    nonisolated private static func inboxDirectory() throws -> URL {
        let manager = FileManager.default
        guard let container = manager.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else { throw InboxError.unavailable }
        let root = container.appendingPathComponent("NeoAppIncoming", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        guard try isDirectoryWithoutSymlink(root) else { throw InboxError.invalidFile }
        return root.resolvingSymlinksInPath().standardizedFileURL
    }

    nonisolated private static func isDirectoryWithoutSymlink(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    nonisolated private static func safeName(_ proposed: String, extension suffix: String) -> String {
        let base = URL(fileURLWithPath: proposed).deletingPathExtension().lastPathComponent
        let forbidden = CharacterSet.controlCharacters.union(.illegalCharacters).union(CharacterSet(charactersIn: "/\\:"))
        let cleaned = base.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let stem = cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "Document" : String(cleaned.prefix(120))
        return "\(stem).\(suffix)"
    }
}
