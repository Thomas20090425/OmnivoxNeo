# Building a Neo App

Neo Apps are native SwiftUI modules compiled into OmniVox Neo. Each registered app has a stable identifier, device rules, declared capabilities, localized metadata, and a workspace belonging to one user profile. The host supplies navigation, import routing, permission controls, and storage. New native code ships in an OmniVox Neo update.

The launcher presents native app icons in a horizontally paged grid. Each launched app fills the iPhone/iPad display and owns an independent navigation stack. The host tab bar stays outside this workspace.

The bundled apps are **Neo Notes** on iPhone/iPad, the supplied notebook module with PencilKit, documents, calculations, and foreground recording; **Neo Documents**, a PDF and UTF-8 text library; and **Neo Focus**, a persistent study timer. Neo Notes uses the updated runtime's on-device Apple speech path when available. The optional Whisper package is not linked.

## Structure

| Source | Responsibility |
| --- | --- |
| `OmnivoxNeo/NeoApps/NeoAppRegistry.swift` | Allowlist of compiled apps and their view factories |
| `NeoApps/Core/NeoAppManifest.swift` | Device rules, capabilities, accepted content types, localized metadata |
| `NeoApps/Core/NeoAppContext.swift` | Launch identity, capability checks, per-app consent and system authorization |
| `NeoApps/Core/NeoAppStorage.swift` | Scoped data, imported document copies and metadata |
| `NeoApps/NeoAppsView.swift` | Launcher presentation, import routing and app lifetime |
| `NeoApps/NeoAppRuntimeView.swift` | Independent navigation, root close dock and permission controls |
| `NeoApps/NeoAppImportInbox.swift` | Durable, unassigned incoming files |
| `NeoApps/Apps/` | Native app implementations |
| `NeoAppsShare/` and `NeoAppsShareShared/` | iOS share extension and app-group handoff |

Paths in the table beginning with `NeoApps/` are relative to `OmnivoxNeo/`.

## Add a compiled app

1. Create a SwiftUI view in `OmnivoxNeo/NeoApps/Apps/`. The synchronized Xcode folder includes it automatically. The host provides the app's independent `NeoNavigationStack`, a close dock at its root, and app permissions; the module owns its content and navigation destinations.
2. Add one registration to `NeoAppRegistry.all`. Keep the identifier stable after release; changing it creates a different storage namespace.
3. Add English and French strings to `OmnivoxNeo/NeoApps.xcstrings`.
4. Build the host and check compact, wide, accessibility text, profile switching, and import flows.

```swift
struct StudyCardsApp: View {
    @ObservedObject var context: NeoAppContext

    var body: some View {
        Text("Your Study Cards", tableName: "NeoApps")
            .neoNavigationTitle(context.manifest.name)
    }
}

// Add this entry to NeoAppRegistry.all:
NeoAppRegistration(
    manifest: NeoAppManifest(
        id: "neo.study-cards",
        nameKey: "Study Cards",
        summaryKey: "Review a little every day.",
        symbolName: "rectangle.on.rectangle",
        devices: [.iPhone, .iPad],
        capabilities: [],
        importedTypeIdentifiers: [],
        iconAssetName: "StudyCardsIcon"
    ),
    makeRoot: { AnyView(StudyCardsApp(context: $0)) }
)
```

Use `.iPad` for an iPad-only app, `.iPhone` for an iPhone-only app, and both for a universal app. Add `.mac` only when the module supports the Mac host. Device checks use the device family. An unfolded iPhone Duo remains an iPhone; screen width never turns it into an iPad. Build layouts from the proposed view size, respect safe areas and Dynamic Type, and use actual reserved-region APIs for paired content that needs to move around a fold.

## Icons and navigation

Add a full-bleed square icon as an imageset in `Assets.xcassets` and put its name in `iconAssetName`. The launcher applies the corner mask; keep the asset itself square. Neo Notes uses the supplied `NeoNotesIcon` artwork. Apps without artwork use their symbol as a temporary fallback. The grid calculates its page capacity from available width, height, and text size; additional registered apps create additional pages without placeholder apps.

The iOS host uses a full-screen cover with interactive dismissal disabled. Standard back gestures pop only the module's own navigation stack. Use `NeoNavigationLink(value:)` plus `.neoNavigationDestination(for:)` so the shell can track its navigation depth. Avoid another `NeoNavigationStack` around the module root.

For an app that switches between its library and editor through local state, mark the root explicitly:

```swift
Group {
    if let note = selectedNote { NoteEditor(note: note) }
    else { NotebookLibrary() }
}
.neoAppRoot(selectedNote == nil)
```

The host close dock appears only when the navigation path is empty and the module reports its root. A 2.2-second hold fills its ring and returns to the launcher; release or drag away cancels. Haptics accelerate on supported devices and can be turned off. Accessibility and keyboard activation offer explicit confirmation instead of requiring a timed gesture. Keep module actions in their own content/toolbars; the close dock reserves its own bottom safe-area space. Do not use `dismiss` at the module root to bypass the host exit control.

## Store data for the current account

The host creates a context with immutable profile and app identity. A module should use only its context, with no direct access to `AppModel`, portal cookies, credentials, or global profile stores.

```swift
try context.storage.writeData(JSONEncoder().encode(cards), named: "cards.json")
if let data = try context.storage.readData(named: "cards.json") {
    cards = try JSONDecoder().decode([Card].self, from: data)
}
```

Storage lives at `Documents/profiles/<profile UUID>/neo-apps/<app ID>/`. Data names must be individual filenames; traversal and arbitrary paths are rejected. Writes and the document index use atomic replacement. Logging out while keeping an account preserves its Neo Apps documents. Deleting the account removes this directory through the existing `ProfileEraser` flow.

A module receives a new context on each launch. The host closes it when its launch ends or the profile locks, cancelling outstanding consent. Presenting an internal document picker or full-screen editor does not end the launch. Cancel module-owned tasks when their work closes. Store resumable state through the context, as Neo Focus does with its deadline.

## Import and export

Declare `.documentImport` and a list of accepted Uniform Type Identifiers. Neo Documents uses `com.adobe.pdf` and `public.plain-text`. An app with no import capability stays visible but disabled in the destination picker, with a reason.

```swift
// After the person explicitly chooses a file:
let document = try context.importDocument(from: selectedURL)
let documents = try context.storage.listDocuments()
let managedURL = try context.storage.documentURL(for: document)
// ShareLink(item: managedURL) exports this app's copy.
try context.storage.deleteDocument(document.id)
```

The framework coordinates and copies security-scoped files, enforces a 100 MB limit, rejects symlinks and unsupported content, parses PDFs, and validates UTF-8 text. It never edits the source document. `documentRevision` changes after a context import so a module can reload its library.

Two external routes are wired:

- **Open In / Copy to OmniVox Neo:** registered document types deliver a file URL. The host copies it into a persistent unassigned inbox, waits for unlock, shows the active account, and asks which Neo App should receive it. **Later** keeps the handoff pending, allowing an account switch before importing.
- **Share → Import into Neo Apps:** the iOS share extension copies PDF/text attachments into the existing app group. Open and unlock OmniVox Neo afterward to choose the destination. A share extension cannot reliably launch its containing app; the implementation uses the supported handoff instead of a private launch workaround. iOS controls which activities each source app exposes.

The share extension and host both need the `group.com.tjokas.OmnivoxNeo` App Group in their provisioning profiles. The new extension bundle ID is `com.tjokas.OmnivoxNeo.NeoAppsShare`. Automatic signing is configured. `ReleaseVersion.xcconfig` supplies the same marketing/build versions to the host, widgets, and share extension.

Adding another format requires a validator and storage/reader support, plus updates to the registry, host document types, and extension activation predicate. A new manifest entry alone does not make a format safe or readable. Incoming files never install or register executable apps.

## Request capabilities when used

Currently brokered capabilities are document import, camera, microphone, and photo library. Document selection itself supplies consent for the selected files; it grants no broad library access. For protected device resources, declare the capability and a localized purpose:

```swift
capabilities: [.camera],
importedTypeIdentifiers: [],
permissionReasonKeys: [.camera: "Scan a page into this notebook."]

// Inside the scan button's action, handle errors and a false response:
if try await context.request(.camera) {
    // Present the module's native capture UI.
}
```

The broker rejects undeclared capabilities and missing purpose strings. It obtains consent for this app/profile, then requests system access only when the feature is used. Neo Notes requests microphone access only from its recording action; the other bundled apps have no sensor permissions. The host supplies bilingual system purpose strings in `InfoPlist.xcstrings`; keep those descriptions accurate to actual use.

The shell's information button lists declared capabilities and lets people revoke module consent. iOS authorizes the containing OmniVox Neo app, so OS permission is shared across modules; module consent remains separate for each profile/app. Always check through the broker before each protected action. Revoking consent must also stop any ongoing capture owned by the module. Add future capability types by implementing their broker, localizable purpose, host configuration, platform availability, and revoke/cleanup behavior together.

Use `context.observeLifecycle` for synchronous resource cleanup on capability revocation or closing. Remove observers when their owner is released. Neo Notes' host adapter connects this to its recording runtime and queries `context.isGranted(.microphone)` without prompting. Its supplied source and the host adapter are compiled only on iOS; the loose source in Downloads and its `Parts`/DemoHost duplicates are not target members.

Neo Notes' speech-model directory is supplied by `context.storage.privateDirectory(named: "speech-models", excludedFromBackup: true)`. It stays inside the profile/app directory removed during account deletion. The host includes a bilingual speech-recognition purpose string. Transcription and model actions remain explicit; opening the module does not request speech permission or download a model.

## Neo Notes ink calculations, paper, and Pencil controls

The integrated source is the updated `NeoNotes 2` folder version, which includes two compiler corrections absent from the loose `NeoNotesApp-2.swift` copy. Host adapters and the root visibility marker are preserved.

A simulator regression reproduced an empty Vision result for clean `1 + 1 =` ink even though the equals detector and numeric evaluator worked. The automatic renderer also hid failed calculations. The integration adds a conservative centerline-geometry fallback for simple arithmetic using 0/1 and operators; it does not guess other digits or arbitrary handwriting. Centerline bounds avoid render-thickness changes when paths are scaled or translated. Equations are isolated around their equals signs before OCR so nearby tall doodles do not absorb them. Handwritten `x` between numbers is normalized to multiplication, without changing typed variable names. Valid transcriptions are evaluated even when Vision reports low prose confidence; the recognized source appears below the answer, in orange when uncertain. Unreadable or invalid calculations display **Check calculation**. Use the hand tool to select and correct the source. Existing ink is rescanned when a notebook opens.

Run `python3 Tests/run-neo-notes-ink-tests.py <booted-simulator-UDID>` for 20 checks against the shipping recognition/evaluation code. Fixtures cover addition, subtraction, zero, translated/zoomed positions, incomplete equals signs, unequal/tilted equals bars, nearby doodles, OCR multiplication, and unsupported ink. An optional second argument supplies a local ink fixture; it is not committed. These fixtures do not replace real handwriting/device testing.

Apple Pencil Pro squeeze is handled on its completed phase. **Tools and styles** and **Notebook settings** include **Squeeze Action**: eraser/previous tool (default), tool settings, undo, or no action. Existing preferences decode with the default eraser action. The handler respects the system's disabled squeeze preference, so enable squeeze in iPad Settings when necessary. The delegate is based on Apple's [squeeze handling API](https://developer.apple.com/documentation/applepencil/handling-squeezes-from-apple-pencil). Physical Pencil Pro squeeze and haptics require hardware verification.

## Localization

SwiftUI copy uses `Text("Source text", tableName: "NeoApps")`. Code and manifest metadata use `NeoAppStrings.text`, which follows the host's selected language. Add both translations to `NeoApps.xcstrings`; do not hardcode a locale inside a module. The separate share process follows the device language and has its own English/French resources. Allow text to wrap and use system text styles.

## Isolation and future expansion

This is a framework boundary for trusted compiled modules. Native modules share one process and the host's OS entitlements; Swift access controls and capability checks cannot isolate malicious native code. All module sources and dependencies must be reviewed as part of the host. A future package split can improve API separation, but it does not create another iOS sandbox.

An in-app catalog can eventually enable or organize already compiled modules per profile. Downloading arbitrary Swift/native executables requires a different distribution design. Apple's [App Review Guidelines 2.5.2 and 4.7](https://developer.apple.com/app-store/review/guidelines/) govern executable code and hosted mini apps; a future downloadable runtime/store needs its own compliance and security design. It is not enabled by this implementation.

Useful primary references: [document-type registration](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundledocumenttypes), [SwiftUI file import](https://developer.apple.com/documentation/swiftui/view/fileimporter(ispresented:allowedcontenttypes:allowsmultipleselection:oncompletion:)), [sharing through an app extension](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/Share.html), and [Apple privacy guidance](https://developer.apple.com/design/human-interface-guidelines/privacy).

## Check a module

Run `Tests/run-neo-app-tests.sh` for framework regression checks, then build the `OmnivoxNeo` scheme. Before shipping, exercise import cancellation and failure, two accounts importing the same filename, profile deletion, incompatible devices, permission denial/revocation, and closing or locking during a task. Validate the share extension on a signed iPhone/iPad. Use Xcode 27.1 and the Duo runtime to check active fold geometry; the available Xcode 26.5 SDK can only compile the fallback path.

Paged notebooks mask live ink and previews to the paper, reject starts in margins/gaps, and clip new stored stroke fragments and exports to page bounds. Borderless notebooks remain unrestricted. Writing on the last page adds one blank page in the same undo transaction; opening an older notebook with a written last page restores that invariant. Camera gestures and erasing do not append pages. `python3 Tests/run-neo-notes-paper-tests.py <booted-simulator-UDID>` checks clipping, transforms, gaps, eraser masks, and page growth.

## Shared UI foundation

All new Neo App UI uses [Neo UI](neo-ui-framework.md), including `NeoNavigationStack`, opaque controls, `.neoSheet`/`.neoAlert`/`.neoContextMenu` and scoped `.neoCommands`. The host installs the scene/presentation boundary. Preserve the module's `.neoAppRoot` marker so intentional hold-to-close remains visible only at its base page. Run the UI architecture check when adding a module.
