# Neo UI

Neo UI is OmniVox Neo's default visual and input foundation. Application-owned
chrome is opaque in light and dark appearances. It uses the profile's accent,
quiet inset controls, semantic text colors, separators and restrained shadows.
There are no Liquid Glass materials, lifted pointer effects, appearance swizzles,
private APIs or legacy-design compatibility flags.

## Where it is adopted

The host tabs, Schedule, Léa, MIO, Account/settings, sign-in and verification,
authenticator setup, agenda, community screens, document readers and every
bundled Neo App use this foundation. Neo Notes keeps its specialized canvas and
compact drawing dock, with shared menus, controls, panels and commands. The
Dawson room lookup is included. The share extension uses its existing opaque
UIKit surface and explicit plain/filled button configurations.

`OmnivoxNeo/UI/` owns visual components and the small platform bridges. The
existing `Neo` roles in `Views/DesignSystem.swift` remain the shared color source;
profile personalization, localization and storage boundaries are preserved.
`NeoOpaqueEffects` also suppresses automatic hover lifting and iOS 26 scroll-edge
visual effects locally, using public view APIs.

## Component API

Install `.neoUIRoot()` once inside each `WindowGroup` scene. Native modal
boundaries install their own overlay and command hosts automatically.

```swift
NeoNavigationStack {
    NeoForm {
        Section("Preferences") {
            NeoToggle("Reminders", isOn: $reminders)
            NeoPicker("Length", selection: $minutes) {
                Text("25 minutes").tag(25)
                Text("45 minutes").tag(45)
            }
        }
    }
    .neoNavigationTitle("Study")
    .neoToolbar {
        NeoToolbarItem(placement: .primaryAction) {
            Button("New", action: create)
        }
    }
}
```

- `NeoNavigationStack`, `NeoNavigationLink`, and `.neoNavigationDestination`
  retain SwiftUI routing and dismissal. Every root and destination has its own
  custom header. Title/action preferences stop at that route boundary.
- `.neoNavigationTitle`, `.neoToolbar`, `NeoToolbarItem/Group` and
  `.neoToolbarTitleMenu` draw opaque app chrome. Notes uses
  `.neoNavigationChromeHidden` while its canvas supplies a specialized header.
- `NeoTabScaffold` keeps visited tabs alive, removes inactive controls from hit
  testing/accessibility/commands, and remembers each reader's full-width request.
  Command-1 through Command-5 select the main tabs.
- `NeoSplitPane` sizes columns from the available window. Its divider supports
  pointer dragging, arrow-key resizing and accessibility adjustment. MIO uses
  this at wide widths and stack navigation in compact windows.
- `NeoControlStyle(emphasis:)` supplies shared targets, hover, focus border,
  disabled state, roles and contrast-aware filled-button text. The standard
  `Button` action/responder/accessibility semantics remain intact.
- `NeoTextFieldStyle` leaves focus ownership with the feature. `NeoSearchField`
  supplies an explicit search field and Command-F. Text selection, IME
  composition and standard editing shortcuts remain native.
- `NeoPicker` uses public iOS 18/macOS 15 subview/tag APIs, including optional
  selections. `.neoPickerStyle(.segmented)` uses adaptive solid segments.
- `NeoToggle`, `NeoSlider`, and `NeoColorPicker` use custom visible controls.
  The iOS slider retains UISlider's native tracking/accessibility with explicit
  opaque thumb artwork and the parent's enabled state. Color selection offers
  a palette, RGB/opacity sliders and hex entry.
- `NeoForm` decomposes sections into custom opaque groups. `NeoList` confines
  the native row-reuse/scroll/selection engine to a plain list; feature-owned
  rows and controls supply its visuals.

Use semantic fonts and labels. Controls target at least 44 points. Avoid fixed
screen dimensions; measure the current container. Dynamic Type can wrap headers,
actions and segments. Reduced-motion settings suppress decorative transitions.

## Menus and presentations

```swift
NeoMenu {
    Button("Duplicate", action: duplicate)
    Button("Delete", role: .destructive, action: requestDeletion)
} label: {
    Label("Actions", systemImage: "ellipsis")
}
```

`.neoContextMenu` supports secondary click, touch hold and an accessibility
Actions command. Menus are hoisted to a scene-local overlay portal so they escape
list clipping. They support arrow focus, Tab, Escape, outside dismissal, nested
menus and return of focus to the trigger. Public environment snapshots preserve
the source's locale, tint, environment objects and dismissal context. Covered
content cannot receive pointer/keyboard activation or VoiceOver focus.

Use `.neoSheet`, `.neoFullScreenCover`, `.neoAlert` and
`.neoConfirmationDialog` with the familiar SwiftUI binding/content signatures.
Dialogs are window-level custom panels, including real editable text fields.
Actions dismiss after executing so a binding's optional model remains available
to the action. `.neoInteractiveDismissDisabled` protects unsaved/security flows
from panel Close, backdrop and Escape dismissal. Features must keep their
explicit Cancel/Save/Continue actions when dismissal is restricted.

`.neoPopover` currently uses the same responsive panel as a custom sheet: it is
full-width on small windows and centered on larger windows. Menus remain
anchored. Native presentation is retained only as a scene/responder/lifecycle
boundary, with application-owned visible surfaces inside it. Native detent
modifiers are not part of the custom panel sizing API.

## Commands, focus and input

```swift
.neoCommands([
    NeoCommand(id: "documents.import", title: "Import Document", key: "o",
               isEnabled: canImport, action: beginImport)
])
```

Commands register through preferences, resolve within the active scene, and
prefer deeper feature scopes when identifiers/shortcuts collide. Inactive tabs,
covered routes and modal-underlying content do not compete. Use stable IDs and
only enable a command when its actual action is available. Native shortcut
resolution is used, with discoverable action names. Do not intercept raw keys or
globally register Copy/Paste/Cut/Select All/Undo: text fields and editors must
keep those responder commands. Notes registers canvas Undo/Redo in its own
responder and retains standard text editing elsewhere. Root close and document
close remain distinct; Neo Apps cannot navigate back into the host by a swipe.

Buttons retain activation semantics for Enter/Space and expose explicit focus
borders. Text fields own their feature's focus binding. Do not install a second
`.focused` binding from a style. Escape belongs to the topmost dismissible
interaction. Avoid global gestures that consume text selection or scrolling.

`neoPointerActivation` handles only modified primary pointer clicks; ordinary
clicks, touch and Pencil remain with the original control. `NeoSelectionState`
provides Command-toggle and Shift-range selection; Notes' library adopts it.
`neoFileDrag` exports a URL supplied by the profile-scoped broker.
`neoFileDrop(allowedContentTypes:action:)` takes a private provider copy, retains
its lease across asynchronous validation/import and cleans it afterward. Notes,
Neo Documents and the launcher use the existing import validation/capability
paths. Dropping a file does not grant unrelated device capabilities.

Notes uses independent pointer/wheel/trackpad navigation recognizers and excludes
indirect-pointer events from PencilKit ink. Touch/Pencil policies remain
separate. Do not replace native scroll views with gesture-based scrolling.

## Window and OS boundaries

Each `WindowGroup` scene owns its tabs, routes, overlays and command resolution.
The generated scene manifest supports multiple scenes; layouts use the available
window rather than `UIScreen` or device-model dimensions. Existing reserved
fold-region geometry is preserved. Shared account/services remain shared across
scenes; this migration does not add concurrent notebook collaboration or a new
external-display document model.

iOS/macOS controls the software keyboard, text-editing/selection menus, permission
and authentication prompts, photo/document pickers, share/export sheets,
WebKit/PDFKit platform content and window/multitasking chrome. These retain their
supported system appearance and behavior. Neo does not modify OS-owned UI.
The two page-style `TabView` engines have no system indicators or tab bar; Neo
supplies their visible page controls. Widgets and their host presentation remain
system-integrated. These boundaries are not a claim to change system-wide glass.

## Verification and development rules

- `python3 Tests/check-neo-ui-architecture.py` rejects native app-owned chrome,
  materials/glass/lift effects and compatibility opt-outs outside framework
  boundaries. It is a source guard, not a screenshot or hardware test.
- `Tests/run-neo-ui-policy-tests.sh` compiles shipping framework code and tests
  command collision/dispatch and collection selection policies.
- `python3 Tests/run-neo-ui-render-probe.py <simulator>` compiles all shipping
  framework sources and checks real picker tags, section layout, native slider
  enabled state/hit region, text bindings/focus and Dynamic Type at runtime.
- `python3 Tests/run-neo-ui-navigation-tests.py <simulator>` checks rendered
  root/destination titles, live action changes, command scopes, header removal,
  route restoration and retained-tab identity/full-width behavior.
- `python3 Tests/run-neo-ui-presentation-tests.py <simulator>` checks custom
  dialog/menu/panel state, environment and presentation lifecycles.
- `Tests/run-neo-notes-ink-tests.py <simulator>` and
  `Tests/run-neo-notes-paper-tests.py <simulator>` check the note fixes.
- Compile both iOS and macOS after changing shared framework APIs. Use a
  disposable simulator/account for UI fixtures; do not overwrite real notes.

New app-owned UI must use these APIs. Add a shared component rather than copying
styling into features. Keep platform exceptions explicit and supported. Test
navigation title/action changes, nested dismissal, disabled controls, optional
picker tags, focus restoration and command isolation whenever touching the
framework. Verify compact/expanded windows, dark mode and accessibility sizes.

Physical mouse/trackpad momentum, modifier-click event delivery, hardware keyboard
focus traversal and mixed Pencil/touch input still need a connected iPad. No
physical device was available during this migration. Simulator rendering and
policy checks do not establish hardware behavior. Stage Manager/external-display
interaction and VoiceOver traversal also require hands-on verification.
