import SwiftUI

/// NavigationStack remains the route and restoration engine. All visible
/// navigation chrome belongs to Neo, including on future system releases.
struct NeoNavigationStack<Root: View>: View {
    private let stack: AnyView

    init(@ViewBuilder root: () -> Root) {
        let root = root()
        stack = AnyView(NavigationStack { NeoPageChrome(isRoot: true) { root } })
    }

    init(path: Binding<NavigationPath>, @ViewBuilder root: () -> Root) {
        let root = root()
        stack = AnyView(NavigationStack(path: path) { NeoPageChrome(isRoot: true) { root } })
    }

    init<Value: Hashable>(path: Binding<[Value]>, @ViewBuilder root: () -> Root) {
        let root = root()
        stack = AnyView(NavigationStack(path: path) { NeoPageChrome(isRoot: true) { root } })
    }

    var body: some View { stack }
}

/// Destination views get their own chrome boundary. Their preferences can
/// never change the root header or the header of a different route.
struct NeoNavigationLink<Label: View>: View {
    private let link: AnyView

    init<Destination: View>(@ViewBuilder destination: () -> Destination,
                            @ViewBuilder label: () -> Label) {
        let destination = destination()
        link = AnyView(NavigationLink {
            NeoPageChrome(isRoot: false) { destination }
        } label: { label() })
    }

    init<Value: Hashable>(value: Value, @ViewBuilder label: () -> Label) {
        link = AnyView(NavigationLink(value: value, label: label))
    }

    init<Destination: View>(_ title: LocalizedStringKey,
                            @ViewBuilder destination: () -> Destination) where Label == Text {
        self.init(destination: destination) { Text(title) }
    }

    init<Title: StringProtocol, Destination: View>(_ title: Title,
                                                  @ViewBuilder destination: () -> Destination) where Label == Text {
        self.init(destination: destination) { Text(title) }
    }

    var body: some View { link.buttonStyle(NeoControlStyle()) }
}

enum NeoToolbarPlacement: Hashable {
    case automatic, primaryAction, secondaryAction, confirmationAction
    case cancellationAction, navigation, topBarLeading, topBarTrailing
    case bottomBar, principal, status, destructiveAction

    fileprivate var isLeading: Bool {
        self == .cancellationAction || self == .navigation || self == .topBarLeading
    }
}

enum NeoNavigationTitleDisplayMode: Equatable { case automatic, inline, large }

private struct NeoToolbarEntry: Identifiable {
    var id: UUID
    var placement: NeoToolbarPlacement
    var content: AnyView
}

private struct NeoChromePreferences {
    var title: Text?
    var titleMenu: AnyView?
    var displayMode: NeoNavigationTitleDisplayMode?
    var hidden = false
    var items: [NeoToolbarEntry] = []

    mutating func merge(_ next: Self) {
        if let title = next.title { self.title = title }
        if let titleMenu = next.titleMenu { self.titleMenu = titleMenu }
        if let displayMode = next.displayMode { self.displayMode = displayMode }
        hidden = hidden || next.hidden
        items += next.items
    }
}

private struct NeoChromePreferenceKey: PreferenceKey {
    static var defaultValue: NeoChromePreferences { NeoChromePreferences() }
    static func reduce(value: inout NeoChromePreferences, nextValue: () -> NeoChromePreferences) {
        value.merge(nextValue())
    }
}

private struct NeoHeaderHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Toolbar items are ordinary views rather than system ToolbarContent. They
/// preserve the caller's environment and let Neo render a fully opaque bar.
struct NeoToolbarItem<Content: View>: View {
    var placement: NeoToolbarPlacement
    @ViewBuilder var content: Content
    @State private var id = UUID()

    init(placement: NeoToolbarPlacement = .automatic, @ViewBuilder content: () -> Content) {
        self.placement = placement
        self.content = content()
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .preference(key: NeoChromePreferenceKey.self,
                        value: NeoChromePreferences(items: [NeoToolbarEntry(id: id, placement: placement, content: AnyView(content))]))
    }
}

struct NeoToolbarItemGroup<Content: View>: View {
    var placement: NeoToolbarPlacement
    @ViewBuilder var content: Content

    init(placement: NeoToolbarPlacement = .automatic, @ViewBuilder content: () -> Content) {
        self.placement = placement
        self.content = content()
    }

    var body: some View {
        NeoToolbarItem(placement: placement) { HStack(spacing: 8) { content } }
    }
}

extension View {
    func neoNavigationTitle(_ title: Text) -> some View {
        transformPreference(NeoChromePreferenceKey.self) { $0.title = title }
    }

    func neoNavigationTitle(_ title: LocalizedStringKey) -> some View {
        neoNavigationTitle(Text(title))
    }

    func neoNavigationTitle<Title: StringProtocol>(_ title: Title) -> some View {
        neoNavigationTitle(Text(title))
    }

    func neoNavigationBarTitleDisplayMode(_ mode: NeoNavigationTitleDisplayMode) -> some View {
        transformPreference(NeoChromePreferenceKey.self) { $0.displayMode = mode }
    }

    func neoNavigationChromeHidden(_ hidden: Bool = true) -> some View {
        transformPreference(NeoChromePreferenceKey.self) { $0.hidden = $0.hidden || hidden }
    }

    func neoToolbar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        background { content().frame(width: 0, height: 0).clipped().accessibilityHidden(true) }
    }

    func neoToolbarTitleMenu<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let menu = AnyView(content())
        return transformPreference(NeoChromePreferenceKey.self) { $0.titleMenu = menu }
    }

    func neoNavigationDestination<Value: Hashable, Destination: View>(
        for data: Value.Type, @ViewBuilder destination: @escaping (Value) -> Destination
    ) -> some View {
        navigationDestination(for: data) { value in
            NeoPageChrome(isRoot: false) { destination(value) }
        }
    }

    func neoNavigationDestination<Destination: View>(
        isPresented: Binding<Bool>, @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        navigationDestination(isPresented: isPresented) {
            NeoPageChrome(isRoot: false, content: destination)
        }
    }

    func neoNavigationDestination<Value: Hashable, Destination: View>(
        item: Binding<Value?>, @ViewBuilder destination: @escaping (Value) -> Destination
    ) -> some View {
        navigationDestination(item: item) { value in
            NeoPageChrome(isRoot: false) { destination(value) }
        }
    }
}

/// One wrapper per route, rather than a global header observing a whole
/// NavigationStack. This is important for independent title/action state.
private struct NeoPageChrome<Content: View>: View {
    var isRoot: Bool
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var headerHeight: CGFloat = 0
    @State private var routeVisible = false
    @Environment(\.neoCommandsEnabled) private var commandsEnabled

    init(isRoot: Bool, @ViewBuilder content: () -> Content) {
        self.isRoot = isRoot
        self.content = content()
    }

    var body: some View {
        content
            .environment(\.neoCommandsEnabled, commandsEnabled && routeVisible)
            .padding(.top, headerHeight)
            .overlayPreferenceValue(NeoChromePreferenceKey.self) { preferences in
                VStack(spacing: 0) {
                    if !preferences.hidden, preferences.title != nil || !preferences.items.isEmpty || !isRoot {
                        header(preferences)
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(key: NeoHeaderHeightKey.self, value: proxy.size.height)
                                }
                            }
                    }
                    Spacer(minLength: 0)
                }
            }
            .onPreferenceChange(NeoHeaderHeightKey.self) { height in
                if abs(headerHeight - height) > 0.5 { headerHeight = height }
            }
            // Consume at this route boundary. Nested stacks and destinations
            // retain separate metadata and cannot leak into parent chrome.
            .transformPreference(NeoChromePreferenceKey.self) { $0 = NeoChromePreferences() }
            .modifier(NeoHideNativeNavigationBars())
            .neoCommands([NeoCommand(id: "navigation.back", title: "Back", key: "[",
                                     isEnabled: !isRoot && routeVisible && commandsEnabled,
                                     action: { dismiss() })])
            .onAppear { routeVisible = true }
            .onDisappear { routeVisible = false }
    }

    private func header(_ preferences: NeoChromePreferences) -> some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                headerRow(preferences, stacked: false)
                headerRow(preferences, stacked: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            if preferences.items.contains(where: { $0.placement == .bottomBar }) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        items(preferences, matching: { $0 == .bottomBar })
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
            }
            Rectangle().fill(Neo.separator).frame(height: 0.5)
        }
        .background(Neo.surface)
        .buttonStyle(NeoControlStyle())
    }

    @ViewBuilder
    private func headerRow(_ preferences: NeoChromePreferences, stacked: Bool) -> some View {
        if stacked || dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    leading(preferences)
                    Spacer(minLength: 4)
                    trailing(preferences)
                }
                title(preferences).padding(.vertical, 5)
            }
        } else {
            HStack(spacing: 10) {
                leading(preferences)
                title(preferences).frame(maxWidth: .infinity, alignment: .leading)
                trailing(preferences)
            }
            .frame(minHeight: 44)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func leading(_ preferences: NeoChromePreferences) -> some View {
        HStack(spacing: 8) {
            if !isRoot {
                Button(action: { dismiss() }) {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(Neo.accent)
                .accessibilityLabel(Text("Back"))
                .accessibilityIdentifier("neo.navigation.back")
            }
            items(preferences, matching: { $0.isLeading })
        }
    }

    private func trailing(_ preferences: NeoChromePreferences) -> some View {
        HStack(spacing: 8) {
            items(preferences, matching: { !$0.isLeading && $0 != .bottomBar && $0 != .principal })
        }
    }

    @ViewBuilder
    private func title(_ preferences: NeoChromePreferences) -> some View {
        if preferences.items.contains(where: { $0.placement == .principal }) {
            items(preferences, matching: { $0 == .principal })
        } else if let title = preferences.title {
            if let menu = preferences.titleMenu {
                NeoMenu {
                    menu
                } label: {
                    HStack(spacing: 6) {
                        title
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .frame(minHeight: 44)
                }
                .font(titleFont(preferences))
                .accessibilityAddTraits(.isHeader)
            } else {
                title.font(titleFont(preferences))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func titleFont(_ preferences: NeoChromePreferences) -> Font {
        preferences.displayMode == .large ? .title2.weight(.bold) : .headline
    }

    private func items(_ preferences: NeoChromePreferences,
                       matching predicate: (NeoToolbarPlacement) -> Bool) -> some View {
        ForEach(preferences.items.filter { predicate($0.placement) }) { item in
            item.content
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }
}

private struct NeoHideNativeNavigationBars: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .toolbar(.hidden, for: .navigationBar)
        #else
        content
        #endif
    }
}

/// A solid, window-relative split layout with a real resizing affordance.
/// It uses native scrolling inside each column; only the divider owns a drag.
struct NeoSplitPane<Sidebar: View, Detail: View>: View {
    let minimum: CGFloat
    let maximum: CGFloat
    let sidebar: Sidebar
    let detail: Detail
    @State private var preferredWidth: CGFloat
    @State private var dragStart: CGFloat?
    @State private var hovering = false
    @FocusState private var dividerFocused: Bool

    init(minimum: CGFloat = 280, ideal: CGFloat = 360, maximum: CGFloat = 460,
         @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.minimum = minimum; self.maximum = maximum
        self.sidebar = sidebar(); self.detail = detail()
        _preferredWidth = State(initialValue: ideal)
    }

    var body: some View {
        GeometryReader { geometry in
            let lower = min(minimum, max(100, geometry.size.width - 180))
            let upper = max(lower, min(maximum, geometry.size.width - 180))
            let width = min(upper, max(lower, preferredWidth))
            HStack(spacing: 0) {
                sidebar.frame(width: width).frame(maxHeight: .infinity).modifier(NeoColumnFocusSection())
                ZStack {
                    Neo.canvas
                    Rectangle().fill(Neo.separator).frame(width: 1)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(hovering || dividerFocused ? Neo.accent : Neo.separator)
                        .frame(width: dividerFocused ? 4 : 3, height: 44)
                }
                .frame(width: 12)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dragStart == nil { dragStart = width }
                        preferredWidth = min(upper, max(lower, (dragStart ?? width) + value.translation.width))
                    }
                    .onEnded { _ in dragStart = nil })
                .onHover { hovering = $0 }
                .focusable().focused($dividerFocused).focusEffectDisabled()
                .onKeyPress(.leftArrow) {
                    preferredWidth = max(lower, width - 10); return .handled
                }
                .onKeyPress(.rightArrow) {
                    preferredWidth = min(upper, width + 10); return .handled
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Resize Sidebar"))
                .accessibilityValue(Text("\(Int(width)) points"))
                .accessibilityAdjustableAction { direction in
                    preferredWidth = min(upper, max(lower, width + (direction == .increment ? 20 : -20)))
                }
                .help(Text("Drag to resize. Use the arrow keys when focused."))
                detail.frame(maxWidth: .infinity, maxHeight: .infinity).modifier(NeoColumnFocusSection())
            }
            .background(Neo.canvas)
        }
    }
}

private struct NeoColumnFocusSection: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.focusSection()
        #else
        content
        #endif
    }
}
