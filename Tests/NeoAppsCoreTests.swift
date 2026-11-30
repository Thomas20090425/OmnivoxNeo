import CoreGraphics
import Foundation
import UniformTypeIdentifiers

// The shipping localization helper needs only the resolved bundle. The CLI
// runner supplies it without standing up a portal session or touching defaults.
@MainActor
final class AppLanguageStore {
    static let shared = AppLanguageStore()
    let bundle = Bundle.main
}

@main
enum NeoAppsCoreTests {
    @MainActor
    static func main() async throws {
        let profileA = UUID()
        let profileB = UUID()
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("NeoAppsCoreTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        // Remove only this run's generated UUID profile directories. No shared
        // profile root, user preference, or existing account is ever removed.
        defer {
            try? FileManager.default.removeItem(at: temporary)
            for profileID in [profileA, profileB] {
                let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("profiles", isDirectory: true)
                    .appendingPathComponent(profileID.uuidString, isDirectory: true)
                try? FileManager.default.removeItem(at: directory)
            }
        }

        let first = try NeoAppStorage(profileID: profileA, appID: "test.documents")
        let otherApp = try NeoAppStorage(profileID: profileA, appID: "test.focus")
        let otherProfile = try NeoAppStorage(profileID: profileB, appID: "test.documents")
        let payload = Data("only profile A / documents".utf8)
        try first.writeData(payload, named: "settings.json")
        try expect(first.readData(named: "settings.json") == payload, "data round trip")
        try expect(otherApp.readData(named: "settings.json") == nil, "per-app data isolation")
        try expect(otherProfile.readData(named: "settings.json") == nil, "per-profile data isolation")
        let privateA = try first.privateDirectory(named: "speech-models", excludedFromBackup: true)
        let privateB = try otherProfile.privateDirectory(named: "speech-models", excludedFromBackup: true)
        try expect(privateA != privateB, "native model directories are profile scoped")
        try expectThrows("native directory traversal is rejected") {
            _ = try first.privateDirectory(named: "../outside")
        }
        for path in ["../outside.json", "/outside.json", "a/b.json", ".hidden", "a..b"] {
            try expectThrows("reject storage path \(path)") { try first.writeData(payload, named: path) }
        }
        for identifier in ["../test", "test/escape", "com..test", "Test", ""] {
            try expectThrows("reject app identifier \(identifier)") {
                _ = try NeoAppStorage(profileID: profileA, appID: identifier)
            }
        }

        let textURL = temporary.appendingPathComponent("lesson.txt")
        let text = Data("Résumé du cours — 你好\n".utf8)
        try text.write(to: textURL)
        let importedText = try first.importDocument(from: textURL, allowedTypes: [.plainText])
        let importedTextURL = try first.documentURL(for: importedText)
        try expect(Data(contentsOf: importedTextURL) == text, "UTF-8 text import")
        try expect(importedText.byteCount == Int64(text.count), "imported size metadata")
        try Data("changed in another app".utf8).write(to: textURL)
        try expect(Data(contentsOf: importedTextURL) == text, "import remains an independent copy")
        try expect(otherApp.listDocuments().isEmpty, "per-app document isolation")
        try expect(otherProfile.listDocuments().isEmpty, "per-profile document isolation")
        let reopened = try NeoAppStorage(profileID: profileA, appID: "test.documents")
        try expect(reopened.listDocuments().map(\.id) == [importedText.id], "document index survives reopening")
        try expectThrows("foreign profile cannot resolve a document") {
            _ = try otherProfile.documentURL(for: importedText)
        }

        let pdfURL = temporary.appendingPathComponent("lecture.pdf")
        try makePDF().write(to: pdfURL)
        let importedPDF = try first.importDocument(from: pdfURL, allowedTypes: [.pdf])
        try expect(importedPDF.contentTypeIdentifier == UTType.pdf.identifier, "PDF type metadata")
        try expectThrows("declared import types restrict incoming files") {
            _ = try first.importDocument(from: textURL, allowedTypes: [.pdf])
        }
        let noMagicPDF = temporary.appendingPathComponent("wrong-header.pdf")
        try Data("not a PDF".utf8).write(to: noMagicPDF)
        try expectThrows("reject PDF with invalid header") {
            _ = try first.importDocument(from: noMagicPDF, allowedTypes: [.pdf])
        }
        let corruptPDF = temporary.appendingPathComponent("corrupt.pdf")
        try Data("%PDF-1.7\nnot a valid PDF structure".utf8).write(to: corruptPDF)
        try expectThrows("reject malformed PDF despite plausible header") {
            _ = try first.importDocument(from: corruptPDF, allowedTypes: [.pdf])
        }
        let invalidText = temporary.appendingPathComponent("invalid.txt")
        try Data([0xff, 0xfe, 0xff]).write(to: invalidText)
        try expectThrows("reject non-UTF-8 plain text") {
            _ = try first.importDocument(from: invalidText, allowedTypes: [.plainText])
        }
        try expect(first.listDocuments().count == 2, "rejected imports do not change the index")
        try first.deleteDocument(importedText.id)
        try expect(!FileManager.default.fileExists(atPath: importedTextURL.path), "deletion removes private copy")
        try expect(first.listDocuments().map(\.id) == [importedPDF.id], "deletion updates persistent index")
        try expect(FileManager.default.fileExists(atPath: textURL.path), "deletion preserves source")

        let importManifest = manifest(id: "test.allowed", capabilities: [.documentImport])
        try expect(importManifest.supportsCurrentDevice, "Mac module is available on the CLI test device")
        let tabletOnly = NeoAppManifest(id: "test.tablet", nameKey: "Test", summaryKey: "Test", symbolName: "doc",
            devices: [.iPad], capabilities: [], importedTypeIdentifiers: [])
        try expect(!tabletOnly.supportsCurrentDevice, "iPad-only module is unavailable on Mac")
        try expectThrows("unsupported device cannot create a module context") {
            _ = try NeoAppContext(manifest: tabletOnly, profileID: profileA)
        }
        try expect(importManifest.supportsImport(of: .pdf), "manifest accepts declared PDF")
        try expect(!importManifest.supportsImport(of: .plainText), "manifest excludes undeclared text type")
        let context = try NeoAppContext(manifest: importManifest, profileID: profileA)
        _ = try context.importDocument(from: pdfURL)
        try expect(context.documentRevision == 1, "host imports publish a document revision")
        try expect(context.pendingPermission == nil, "explicit file import does not prompt for unrelated access")

        let restricted = try NeoAppContext(manifest: manifest(id: "test.restricted", capabilities: []), profileID: profileA)
        for capability in NeoAppCapability.allCases {
            try await expectThrowsAsync("undeclared capability \(capability.rawValue) fails before prompting") {
                _ = try await restricted.request(capability)
            }
            try expect(restricted.pendingPermission == nil, "no prompt for undeclared \(capability.rawValue)")
        }
        try expectThrows("undeclared document import is rejected") {
            _ = try restricted.importDocument(from: pdfURL)
        }

        let captureContext = try NeoAppContext(manifest: manifest(id: "test.capture", capabilities: [.microphone]), profileID: profileA)
        var revocations = 0
        var closes = 0
        let observer = captureContext.observeLifecycle { event in
            switch event {
            case .capabilityRevoked(.microphone): revocations += 1
            case .closing: closes += 1
            default: break
            }
        }
        try captureContext.revoke(.microphone)
        try expect(revocations == 1, "capture stops synchronously before revoke returns")
        captureContext.removeLifecycleObserver(observer)
        try captureContext.revoke(.microphone)
        try expect(revocations == 1, "removed capture observer is not called")
        captureContext.observeLifecycle { event in
            if case .closing = event { closes += 1 }
        }
        captureContext.close()
        captureContext.close()
        try expect(closes == 1, "closing notification is synchronous and idempotent")
        var lateObserverClosed = false
        captureContext.observeLifecycle { event in
            if case .closing = event { lateObserverClosed = true }
        }
        try expect(lateObserverClosed, "late observer cannot treat a closed module as active")

        context.close()
        try await expectThrowsAsync("closed module cannot request a capability") {
            _ = try await context.request(.documentImport)
        }
        print("PASS: Neo Apps storage, imports, device/type rules, and capability regression checks")
    }

    @MainActor
    private static func manifest(id: String, capabilities: Set<NeoAppCapability>) -> NeoAppManifest {
        NeoAppManifest(id: id, nameKey: "Test", summaryKey: "Test", symbolName: "doc",
            devices: [.mac], capabilities: capabilities, importedTypeIdentifiers: [UTType.pdf.identifier])
    }

    private static func makePDF() throws -> Data {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        guard let consumer = CGDataConsumer(data: data),
              let graphics = CGContext(consumer: consumer, mediaBox: &bounds, nil) else {
            throw TestFailure(message: "could not create PDF fixture")
        }
        graphics.beginPDFPage(nil)
        graphics.setFillColor(CGColor(gray: 0.8, alpha: 1))
        graphics.fill(bounds)
        graphics.endPDFPage()
        graphics.closePDF()
        return data as Data
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw TestFailure(message: message) }
    }

    private static func expectThrows(_ message: String, _ operation: () throws -> Void) throws {
        do { try operation() } catch { return }
        throw TestFailure(message: message)
    }

    @MainActor
    private static func expectThrowsAsync(_ message: String, _ operation: () async throws -> Void) async throws {
        do { try await operation() } catch { return }
        throw TestFailure(message: message)
    }
}

private struct TestFailure: LocalizedError {
    let message: String
    var errorDescription: String? { "FAIL: " + message }
}
