import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Modifier-click is a distinct selection operation, never a second activation
/// of the feature's ordinary Button. Touch, Pencil, unmodified clicks, scrolling,
/// and secondary clicks remain with their original controls and recognizers.
extension View {
    @ViewBuilder
    func neoPointerActivation(isEnabled: Bool = true, action: @escaping (EventModifiers) -> Void) -> some View {
        #if os(iOS)
        gesture(NeoModifiedPointerGesture(isEnabled: isEnabled, action: action))
        #elseif os(macOS)
        background(NeoModifiedClickObserver(isEnabled: isEnabled, action: action))
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct NeoModifiedPointerGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    var action: (EventModifiers) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer()
        recognizer.delegate = context.coordinator
        recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        recognizer.buttonMaskRequired = .primary
        recognizer.cancelsTouchesInView = true
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = true
        context.coordinator.isEnabled = isEnabled
        return recognizer
    }
    func updateUIGestureRecognizer(_ recognizer: UITapGestureRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
    }
    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        guard recognizer.state == .ended, context.coordinator.accepted else { return }
        action(context.coordinator.modifiers)
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled = true
        var accepted = false
        var modifiers: EventModifiers = []
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
            // Keep the modifiers from mouse-down through mouse-up; the
            // button mask may be empty on the release event.
            if let touches = event.allTouches, !touches.contains(where: { $0.phase == .began }) { return accepted }
            let flags = event.modifierFlags
            accepted = isEnabled && event.buttonMask.contains(.primary)
                && !flags.intersection([.command, .shift]).isEmpty
            modifiers = []
            if flags.contains(.command) { modifiers.insert(.command) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.alternate) { modifiers.insert(.option) }
            if flags.contains(.control) { modifiers.insert(.control) }
            return accepted
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            accepted && touch.type == .indirectPointer
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            accepted
        }
    }
}
#elseif os(macOS)
/// NSGestureRecognizerRepresentable requires macOS26. This public AppKit bridge
/// keeps modifier selection working on the app's supported macOS15 minimum.
private struct NeoModifiedClickObserver: NSViewRepresentable {
    var isEnabled: Bool
    var action: (EventModifiers) -> Void
    func makeNSView(context: Context) -> Observer { Observer() }
    func updateNSView(_ view: Observer, context: Context) {
        view.acceptsModifiedClick = isEnabled; view.action = action
    }
    static func dismantleNSView(_ view: Observer, coordinator: ()) { view.detach() }

    final class Observer: NSView, NSGestureRecognizerDelegate {
        var acceptsModifiedClick = true
        var action: ((EventModifiers) -> Void)?
        private weak var attached: NSView?
        private var recognizer: NSClickGestureRecognizer?
        private var modifiers: EventModifiers = []
        private var accepted = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); detach()
            guard let content = window?.contentView else { return }
            let click = NSClickGestureRecognizer(target: self, action: #selector(clicked(_:)))
            click.buttonMask = 1
            click.delegate = self
            click.delaysPrimaryMouseButtonEvents = true
            content.addGestureRecognizer(click); attached = content; recognizer = click
        }
        func detach() {
            if let recognizer { attached?.removeGestureRecognizer(recognizer) }
            recognizer = nil; attached = nil
        }
        func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
            let flags = event.modifierFlags
            let point = convert(event.locationInWindow, from: nil)
            accepted = acceptsModifiedClick && window != nil && !isHiddenOrHasHiddenAncestor
                && bounds.contains(point) && !flags.intersection([.command, .shift]).isEmpty
            modifiers = []
            if flags.contains(.command) { modifiers.insert(.command) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.option) { modifiers.insert(.option) }
            if flags.contains(.control) { modifiers.insert(.control) }
            return accepted
        }
        func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: NSGestureRecognizer) -> Bool { accepted }
        @objc private func clicked(_ sender: NSClickGestureRecognizer) {
            guard sender.state == .ended, accepted else { return }
            action?(modifiers)
        }
    }
}
#endif


/// Reusable range/toggle selection policy for pointer-operated collections.
/// Ordinary activation returns false, leaving open/activate to the feature.
struct NeoSelectionState<ID: Hashable> {
    var ids: Set<ID> = []
    var anchor: ID?

    mutating func activate(_ id: ID, orderedIDs: [ID], modifiers: EventModifiers) -> Bool {
        guard !modifiers.intersection([.command, .shift]).isEmpty else { return false }
        let available = Set(orderedIDs)
        ids.formIntersection(available)
        guard available.contains(id) else { return true }
        if modifiers.contains(.shift) {
            if let anchor, let start = orderedIDs.firstIndex(of: anchor), let end = orderedIDs.firstIndex(of: id) {
                let range = Set(orderedIDs[min(start, end)...max(start, end)])
                if modifiers.contains(.command) { ids.formUnion(range) } else { ids = range }
            } else {
                if modifiers.contains(.command) { ids.insert(id) } else { ids = [id] }
                anchor = id
            }
        } else {
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
            anchor = id
        }
        return true
    }
}

/// File providers may revoke their source URL when the drop completes. A
/// Transferable imports a private copy before invoking an asynchronous feature
/// importer; the lease removes it after the importer releases the drop.
nonisolated private struct NeoDroppedFile: Transferable {
    let lease: NeoDroppedFileLease
    var url: URL { lease.url }
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .data) { received in
            let values = try received.file.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NeoDrop-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            do {
                let destination = directory.appendingPathComponent(received.file.lastPathComponent)
                try FileManager.default.copyItem(at: received.file, to: destination)
                return NeoDroppedFile(lease: NeoDroppedFileLease(url: destination, directory: directory))
            } catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
        }
    }
}
nonisolated private final class NeoDroppedFileLease: Sendable {
    let url: URL
    let directory: URL
    init(url: URL, directory: URL) { self.url = url; self.directory = directory }
    deinit { try? FileManager.default.removeItem(at: directory) }
}
private struct NeoFileDropModifier: ViewModifier {
    var isEnabled: Bool
    var allowedContentTypes: [UTType]
    var action: @MainActor ([URL]) async -> Void
    @State private var targeted = false
    func body(content: Content) -> some View {
        content.dropDestination(for: NeoDroppedFile.self) { files, _ in
            guard isEnabled else { return false }
            let accepted = files.filter { file in
                let type = UTType(filenameExtension: file.url.pathExtension) ?? .data
                return allowedContentTypes.contains { type.conforms(to: $0) }
            }
            guard !accepted.isEmpty else { return false }
            Task { @MainActor in
                // Capture the leases through completion, including suspension
                // inside the importer's validation/storage operations.
                await action(accepted.map(\.url))
                withExtendedLifetime(accepted) {}
            }
            return true
        } isTargeted: { targeted = isEnabled && $0 }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Neo.accent, lineWidth: 3)
                    .padding(3).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}
extension View {
    func neoFileDrop(isEnabled: Bool = true, allowedContentTypes: [UTType],
                     action: @escaping @MainActor ([URL]) async -> Void) -> some View {
        modifier(NeoFileDropModifier(isEnabled: isEnabled, allowedContentTypes: allowedContentTypes, action: action))
    }
}
