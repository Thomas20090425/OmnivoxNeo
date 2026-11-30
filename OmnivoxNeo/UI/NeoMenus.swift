import SwiftUI
import Combine
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
final class NeoOverlayCoordinator: ObservableObject {
    struct MenuPresentation: Identifiable {
        let id = UUID()
        let owner: UUID
        let anchor: CGRect
        let environment: EnvironmentValues?
        let content: AnyView
    }
    @Published private(set) var menu: MenuPresentation?
    struct DialogPresentation: Identifiable {
        let id = UUID()
        let owner: UUID
        let environment: EnvironmentValues?
        let content: AnyView
    }
    @Published private(set) var dialog: DialogPresentation?
    @Published private(set) var ancestors: [MenuPresentation] = []

    func presentDialog(owner: UUID, environment: EnvironmentValues? = nil, content: AnyView) {
        close()
        dialog = DialogPresentation(owner: owner, environment: environment, content: content)
    }
    func closeDialog(owner: UUID) { if dialog?.owner == owner { dialog = nil } }


    func present(owner: UUID, anchor: CGRect, submenu: Bool, environment: EnvironmentValues? = nil, content: AnyView) {
        if submenu, let menu { ancestors.append(menu) } else { ancestors.removeAll() }
        menu = MenuPresentation(owner: owner, anchor: anchor, environment: environment, content: content)
    }
    func close() { menu = nil; ancestors.removeAll() }
    func back() {
        if let previous = ancestors.popLast() { menu = previous } else { close() }
    }
    func remove(owner: UUID) {
        if menu?.owner == owner || ancestors.contains(where: { $0.owner == owner }) { close() }
    }
}

private struct NeoOverlayCoordinatorKey: EnvironmentKey {
    static let defaultValue: NeoOverlayCoordinator? = nil
}
private struct NeoMenuFocusRegistryKey: EnvironmentKey { static let defaultValue: NeoMenuFocusRegistry? = nil }
private struct NeoControlDidActivateKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private struct NeoInsideMenuKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Called after a control's action, preserving optional model data used by
    /// confirmation handlers. Submenu triggers opt out to keep their new menu.
    var neoMenuFocusRegistry: NeoMenuFocusRegistry? {
        get { self[NeoMenuFocusRegistryKey.self] }
        set { self[NeoMenuFocusRegistryKey.self] = newValue }
    }
    var neoControlDidActivate: (() -> Void)? {
        get { self[NeoControlDidActivateKey.self] }
        set { self[NeoControlDidActivateKey.self] = newValue }
    }
    var neoOverlayCoordinator: NeoOverlayCoordinator? {
        get { self[NeoOverlayCoordinatorKey.self] }
        set { self[NeoOverlayCoordinatorKey.self] = newValue }
    }
    fileprivate var neoInsideMenu: Bool {
        get { self[NeoInsideMenuKey.self] }
        set { self[NeoInsideMenuKey.self] = newValue }
    }
}

extension View {
    /// Install once per scene/presentation boundary. Overlay coordinates stay in
    /// this window, and menus escape clipping in lists and scroll containers.
    func neoOverlayHost() -> some View { modifier(NeoOverlayHostModifier()).modifier(NeoOpaqueEffects()) }

    func neoContextMenu<MenuContent: View>(@ViewBuilder menuItems: @escaping () -> MenuContent) -> some View {
        modifier(NeoContextMenuModifier(menuItems: menuItems))
    }
}

private struct NeoOverlayHostModifier: ViewModifier {
    @StateObject private var coordinator = NeoOverlayCoordinator()
    @Environment(\.self) private var environment
    func body(content: Content) -> some View {
        content
            .environment(\.neoOverlayCoordinator, coordinator)
            .environment(\.neoCommandsEnabled, coordinator.menu == nil && coordinator.dialog == nil)
            .accessibilityHidden(coordinator.menu != nil || coordinator.dialog != nil)
            .disabled(coordinator.menu != nil || coordinator.dialog != nil)
            .overlay {
                GeometryReader { geometry in
                    ZStack {
                        if let dialog = coordinator.dialog {
                            dialog.content.environment(\.self, dialog.environment ?? environment).id(dialog.id)
                        }
                        if let menu = coordinator.menu {
                            NeoMenuPortal(menu: menu, coordinator: coordinator, geometry: geometry)
                                .id(menu.id)
                        }
                    }
                }
            }
            .onDisappear { coordinator.close() }
    }
}

struct NeoMenu<MenuContent: View, LabelContent: View>: View {
    @Environment(\.neoOverlayCoordinator) private var coordinator
    @Environment(\.self) private var environment
    @Environment(\.neoInsideMenu) private var submenu
    @State private var anchor = CGRect.zero
    @State private var owner = UUID()
    @FocusState private var triggerFocused: Bool
    @State private var restoreKeyboardFocus = false
    let content: () -> MenuContent
    let label: () -> LabelContent

    init(@ViewBuilder content: @escaping () -> MenuContent, @ViewBuilder label: @escaping () -> LabelContent) {
        self.content = content; self.label = label
    }

    var body: some View {
        Button(action: open) { label() }
            .buttonStyle(NeoMenuTriggerStyle())
            .focused($triggerFocused)
            .onReceive(menuOwners) { owner in
                if owner == nil && restoreKeyboardFocus { triggerFocused = true; restoreKeyboardFocus = false }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.onAppear { anchor = proxy.frame(in: .global) }
                        .onChange(of: proxy.frame(in: .global)) { _, value in anchor = value }
                }
            }
            .accessibilityHint(Text("Shows available actions"))
            .onDisappear { if !submenu { coordinator?.remove(owner: owner) } }
    }

    private var menuOwners: AnyPublisher<UUID?, Never> {
        coordinator?.$menu.map { $0?.owner }.eraseToAnyPublisher()
            ?? Just(nil as UUID?).eraseToAnyPublisher()
    }
    private func open() {
        restoreKeyboardFocus = triggerFocused
        coordinator?.present(owner: owner, anchor: anchor, submenu: submenu, environment: environment, content: AnyView(content()))
    }
}

extension NeoMenu where LabelContent == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder content: @escaping () -> MenuContent) {
        self.init(content: content) { Text(title) }
    }
    @_disfavoredOverload
    init(_ title: String, @ViewBuilder content: @escaping () -> MenuContent) {
        self.init(content: content) { Text(title) }
    }
}
extension NeoMenu where LabelContent == Label<Text, Image> {
    init(_ title: LocalizedStringKey, systemImage: String, @ViewBuilder content: @escaping () -> MenuContent) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }
    @_disfavoredOverload
    init(_ title: String, systemImage: String, @ViewBuilder content: @escaping () -> MenuContent) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }
}

private struct NeoMenuTriggerStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) { configuration.label }
            .buttonStyle(NeoControlStyle())
            .environment(\.neoControlDidActivate, nil)
    }
}

@MainActor
final class NeoMenuFocusRegistry: ObservableObject {
    @Published var current: UUID?
    private var order: [UUID] = []
    func register(_ id: UUID) {
        guard !order.contains(id) else { return }
        order.append(id)
        if current == nil { current = id }
    }
    func unregister(_ id: UUID) {
        order.removeAll { $0 == id }
        if current == id { current = order.first }
    }
    func move(_ delta: Int) {
        guard !order.isEmpty else { return }
        let index = current.flatMap { order.firstIndex(of: $0) } ?? 0
        current = order[(index + delta + order.count) % order.count]
    }
}

extension View {
    func neoMenuControl(focused: FocusState<Bool>.Binding) -> some View {
        modifier(NeoMenuControlModifier(focused: focused))
    }
}
private struct NeoMenuControlModifier: ViewModifier {
    @Environment(\.neoMenuFocusRegistry) private var registry
    var focused: FocusState<Bool>.Binding
    @ViewBuilder func body(content: Content) -> some View {
        if let registry {
            content.modifier(NeoMenuFocusRegistration(registry: registry, focused: focused))
        } else { content }
    }
}
private struct NeoMenuFocusRegistration: ViewModifier {
    @ObservedObject var registry: NeoMenuFocusRegistry
    var focused: FocusState<Bool>.Binding
    @Environment(\.isEnabled) private var enabled
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.onAppear { if enabled { registry.register(id) } }
            .onDisappear { registry.unregister(id) }
            .onChange(of: enabled) { _, value in
                if value { registry.register(id) } else { registry.unregister(id) }
            }
            .onChange(of: registry.current, initial: true) { _, value in focused.wrappedValue = value == id }
            .onChange(of: focused.wrappedValue) { _, value in if value { registry.current = id } }
    }
}

private struct NeoMenuPortal: View {
    let menu: NeoOverlayCoordinator.MenuPresentation
    @ObservedObject var coordinator: NeoOverlayCoordinator
    let geometry: GeometryProxy
    @StateObject private var focus = NeoMenuFocusRegistry()
    @State private var measuredHeight: CGFloat = 220
    @AccessibilityFocusState private var menuFocused: Bool
    @Environment(\.self) private var environment

    private var menuEnvironment: EnvironmentValues {
        var result = menu.environment ?? environment
        result.neoInsideMenu = true
        result.neoOverlayCoordinator = coordinator
        result.neoMenuFocusRegistry = focus
        result.neoControlDidActivate = { coordinator.close() }
        result.neoCommandsEnabled = true
        return result
    }

    var body: some View {
        let origin = geometry.frame(in: .global).origin
        let width = min(330, max(220, geometry.size.width - 24))
        let height = min(max(60, measuredHeight), max(80, geometry.size.height - 24))
        let anchor = menu.anchor.offsetBy(dx: -origin.x, dy: -origin.y)
        let x = min(max(12, anchor.minX), max(12, geometry.size.width - width - 12))
        let below = anchor.maxY + 6
        let y = below + height <= geometry.size.height - 12 ? below : max(12, anchor.minY - height - 6)
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.12).ignoresSafeArea().contentShape(Rectangle())
                .onTapGesture { coordinator.close() }
                .accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if !coordinator.ancestors.isEmpty {
                        Button { coordinator.back() } label: { Label("Back", systemImage: "chevron.left") }
                            .buttonStyle(NeoControlStyle())
                        Divider()
                    }
                    menu.content
                        .buttonStyle(NeoMenuItemStyle(coordinator: coordinator))
                        .environment(\.self, menuEnvironment)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: NeoMenuHeightKey.self, value: proxy.size.height)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onPreferenceChange(NeoMenuHeightKey.self) { measuredHeight = $0 }
            .frame(width: width, height: height)
            .background(Neo.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Neo.separator, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
            .offset(x: x, y: y)
            .accessibilityAddTraits(.isModal)
            .accessibilityFocused($menuFocused)
            .onKeyPress(.downArrow) { focus.move(1); return .handled }
            .onKeyPress(.upArrow) { focus.move(-1); return .handled }
            .onKeyPress(.escape) { coordinator.close(); return .handled }
            .overlay(alignment: .topTrailing) {
                Button("Dismiss Menu") { coordinator.close() }
                    .keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true)
            }
        }
        .onAppear { menuFocused = true }
    }
}

private struct NeoMenuHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 220
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct NeoMenuItemStyle: PrimitiveButtonStyle {
    let coordinator: NeoOverlayCoordinator
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) {
            configuration.trigger(); coordinator.close()
        } label: { configuration.label.frame(maxWidth: .infinity, alignment: .leading) }
            .buttonStyle(NeoControlStyle())
    }
}

private struct NeoContextMenuModifier<MenuContent: View>: ViewModifier {
    @Environment(\.neoOverlayCoordinator) private var coordinator
    @Environment(\.isEnabled) private var enabled
    @Environment(\.self) private var environment
    @State private var anchor = CGRect.zero
    @State private var owner = UUID()
    let menuItems: () -> MenuContent
    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear.onAppear { anchor = proxy.frame(in: .global) }
                        .onChange(of: proxy.frame(in: .global)) { _, value in anchor = value }
                    #if os(iOS)
                    NeoSecondaryClickObserver { point in open(at: point) }
                    #elseif os(macOS)
                    NeoSecondaryClickMacObserver { point in
                        open(at: CGPoint(x: anchor.minX + point.x, y: anchor.minY + point.y))
                    }
                    #endif
                }
            }
            .accessibilityAction(named: Text("Actions")) { open(at: nil) }
            .onDisappear { coordinator?.remove(owner: owner) }
    }
    private func open(at point: CGPoint?) {
        guard enabled, coordinator?.menu == nil, coordinator?.dialog == nil else { return }
        let rect = point.map { CGRect(x: $0.x, y: $0.y, width: 1, height: 1) } ?? anchor
        coordinator?.present(owner: owner, anchor: rect, submenu: false, environment: environment, content: AnyView(menuItems()))
    }
}

#if os(iOS)
/// Scope public secondary-click and touch-hold recognizers to this marker's
/// visible bounds. Sibling rows cannot all open. Ordinary taps, pointer primary
/// clicks, Pencil input and moving scroll gestures retain their own handling.
private struct NeoSecondaryClickObserver: UIViewRepresentable {
    var action: (CGPoint) -> Void
    func makeUIView(context: Context) -> Marker {
        let view = Marker(); view.isUserInteractionEnabled = false; view.action = action; return view
    }
    func updateUIView(_ uiView: Marker, context: Context) { uiView.action = action }
    static func dismantleUIView(_ uiView: Marker, coordinator: ()) { uiView.detach() }
    final class Marker: UIView, UIGestureRecognizerDelegate {
        var action: ((CGPoint) -> Void)?
        weak var attached: UIView?
        private var recognizer: UITapGestureRecognizer?
        private var longPress: UILongPressGestureRecognizer?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(clicked(_:)))
            tap.buttonMaskRequired = .secondary
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
            tap.cancelsTouchesInView = false; tap.delaysTouchesBegan = false; tap.delaysTouchesEnded = false
            tap.delegate = self
            window.addGestureRecognizer(tap); attached = window; recognizer = tap
            let press = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
            press.minimumPressDuration = 0.5; press.allowableMovement = 10
            press.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            // Recognition cancels the row's primary action, preventing a long
            // press from both opening a context menu and launching the item.
            // Movement fails it naturally, leaving scrolling with its momentum.
            press.cancelsTouchesInView = true; press.delegate = self
            window.addGestureRecognizer(press); longPress = press
        }
        func detach() {
            if let recognizer { attached?.removeGestureRecognizer(recognizer) }
            if let longPress { attached?.removeGestureRecognizer(longPress) }
            recognizer = nil; longPress = nil; attached = nil
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window, !isHidden, alpha > 0 else { return false }
            let point = touch.location(in: window)
            var visible = convert(bounds, to: window)
            var ancestor: UIView? = superview
            while let view = ancestor {
                if view.isHidden || view.alpha <= 0 { return false }
                if view.clipsToBounds { visible = visible.intersection(view.convert(view.bounds, to: window)) }
                ancestor = view.superview
            }
            return visible.contains(point)
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // Secondary clicks never block a primary gesture. A recognized
            // touch hold cancels the tap on its owning row; a pan wins on move.
            gestureRecognizer === recognizer
        }
        @objc private func held(_ sender: UILongPressGestureRecognizer) {
            guard sender.state == .began, let window else { return }
            action?(sender.location(in: window))
        }
        @objc private func clicked(_ sender: UITapGestureRecognizer) {
            guard sender.state == .ended, let window else { return }
            action?(sender.location(in: window))
        }
    }
}
#endif

#if os(macOS)
private struct NeoSecondaryClickMacObserver: NSViewRepresentable {
    var action: (CGPoint) -> Void
    func makeNSView(context: Context) -> Marker { let view = Marker(); view.action = action; return view }
    func updateNSView(_ nsView: Marker, context: Context) { nsView.action = action }
    static func dismantleNSView(_ nsView: Marker, coordinator: ()) { nsView.detach() }
    final class Marker: NSView {
        var action: ((CGPoint) -> Void)?
        var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
                guard let self, event.window == self.window, !self.isHiddenOrHasHiddenAncestor else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                if self.visibleRect.contains(point) { self.action?(point); return nil }
                return event
            }
        }
        func detach() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
#endif
