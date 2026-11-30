import SwiftUI

private struct NeoDismissDisabledKey: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// App-owned presentation chrome. Native presentation remains only the scene /
/// responder boundary, so dismiss(), state restoration and child lifecycles work.
extension View {
    func neoInteractiveDismissDisabled(_ disabled: Bool = true) -> some View {
        preference(key: NeoDismissDisabledKey.self, value: disabled)
    }

    func neoSheet<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                @ViewBuilder content: @escaping () -> Content) -> some View {
        neoFullScreenCover(isPresented: isPresented, onDismiss: onDismiss) {
            NeoSheetPanel { content() }
        }
    }

    func neoSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                    @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        neoFullScreenCover(item: item, onDismiss: onDismiss) { value in
            NeoSheetPanel { content(value) }
        }
    }

    func neoPopover<Content: View>(isPresented: Binding<Bool>,
                                  attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
                                  arrowEdge: Edge = .top,
                                  @ViewBuilder content: @escaping () -> Content) -> some View {
        neoSheet(isPresented: isPresented, content: content)
    }

    func neoPopover<Item: Identifiable, Content: View>(item: Binding<Item?>,
                                                       attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
                                                       arrowEdge: Edge = .top,
                                                       @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        neoSheet(item: item, content: content)
    }

    @ViewBuilder
    func neoFullScreenCover<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                           @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss) {
            content().modifier(NeoCommandHost()).buttonStyle(NeoControlStyle()).toggleStyle(NeoSwitchStyle()).textFieldStyle(NeoTextFieldStyle()).neoOverlayHost().background(Neo.canvas).presentationBackground(.clear)
        }
        #else
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().modifier(NeoCommandHost()).buttonStyle(NeoControlStyle()).toggleStyle(NeoSwitchStyle()).textFieldStyle(NeoTextFieldStyle()).neoOverlayHost().background(Neo.canvas).frame(minWidth: 420, minHeight: 400)
        }
        #endif
    }

    @ViewBuilder
    func neoFullScreenCover<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                               @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, onDismiss: onDismiss) { value in
            content(value).modifier(NeoCommandHost()).buttonStyle(NeoControlStyle()).toggleStyle(NeoSwitchStyle()).textFieldStyle(NeoTextFieldStyle()).neoOverlayHost().background(Neo.canvas).presentationBackground(.clear)
        }
        #else
        sheet(item: item, onDismiss: onDismiss) { value in
            content(value).modifier(NeoCommandHost()).buttonStyle(NeoControlStyle()).toggleStyle(NeoSwitchStyle()).textFieldStyle(NeoTextFieldStyle()).neoOverlayHost().background(Neo.canvas).frame(minWidth: 420, minHeight: 400)
        }
        #endif
    }

    func neoAlert<Actions: View, Message: View>(_ title: Text, isPresented: Binding<Bool>,
                                               @ViewBuilder actions: @escaping () -> Actions,
                                               @ViewBuilder message: @escaping () -> Message) -> some View {
        neoDialog(title, isPresented: isPresented, actions: actions, message: message)
    }
    func neoAlert<Actions: View, Message: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>,
                                               @ViewBuilder actions: @escaping () -> Actions,
                                               @ViewBuilder message: @escaping () -> Message) -> some View {
        neoDialog(Text(title), isPresented: isPresented, actions: actions, message: message)
    }
    @_disfavoredOverload
    func neoAlert<Actions: View, Message: View>(_ title: String, isPresented: Binding<Bool>,
                                               @ViewBuilder actions: @escaping () -> Actions,
                                               @ViewBuilder message: @escaping () -> Message) -> some View {
        neoDialog(Text(title), isPresented: isPresented, actions: actions, message: message)
    }
    func neoAlert<Actions: View>(_ title: Text, isPresented: Binding<Bool>,
                                 @ViewBuilder actions: @escaping () -> Actions) -> some View {
        neoDialog(title, isPresented: isPresented, actions: actions, message: { EmptyView() })
    }
    func neoAlert<Actions: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>,
                                 @ViewBuilder actions: @escaping () -> Actions) -> some View {
        neoDialog(Text(title), isPresented: isPresented, actions: actions, message: { EmptyView() })
    }
    @_disfavoredOverload
    func neoAlert<Actions: View>(_ title: String, isPresented: Binding<Bool>,
                                 @ViewBuilder actions: @escaping () -> Actions) -> some View {
        neoDialog(Text(title), isPresented: isPresented, actions: actions, message: { EmptyView() })
    }

    func neoConfirmationDialog<Actions: View, Message: View>(_ title: Text, isPresented: Binding<Bool>,
                                                            titleVisibility: Visibility = .automatic,
                                                            @ViewBuilder actions: @escaping () -> Actions,
                                                            @ViewBuilder message: @escaping () -> Message) -> some View {
        neoDialog(title, isPresented: isPresented, actions: actions, message: message)
    }
    func neoConfirmationDialog<Actions: View, Message: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>,
                                                            titleVisibility: Visibility = .automatic,
                                                            @ViewBuilder actions: @escaping () -> Actions,
                                                            @ViewBuilder message: @escaping () -> Message) -> some View {
        neoDialog(Text(title), isPresented: isPresented, actions: actions, message: message)
    }
    @_disfavoredOverload
    func neoConfirmationDialog<Actions: View, Message: View>(_ title: String, isPresented: Binding<Bool>,
                                                            titleVisibility: Visibility = .automatic,
                                                            @ViewBuilder actions: @escaping () -> Actions,
                                                            @ViewBuilder message: @escaping () -> Message) -> some View {
        neoDialog(Text(title), isPresented: isPresented, actions: actions, message: message)
    }
    func neoConfirmationDialog<Actions: View>(_ title: Text, isPresented: Binding<Bool>,
                                             titleVisibility: Visibility = .automatic,
                                             @ViewBuilder actions: @escaping () -> Actions) -> some View {
        neoDialog(title, isPresented: isPresented, actions: actions, message: { EmptyView() })
    }
    func neoConfirmationDialog<Actions: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>,
                                             titleVisibility: Visibility = .automatic,
                                             @ViewBuilder actions: @escaping () -> Actions) -> some View {
        neoDialog(Text(title), isPresented: isPresented, actions: actions, message: { EmptyView() })
    }
    @_disfavoredOverload
    func neoConfirmationDialog<Actions: View>(_ title: String, isPresented: Binding<Bool>,
                                             titleVisibility: Visibility = .automatic,
                                             @ViewBuilder actions: @escaping () -> Actions) -> some View {
        neoDialog(Text(title), isPresented: isPresented, actions: actions, message: { EmptyView() })
    }

    private func neoDialog<Actions: View, Message: View>(_ title: Text, isPresented: Binding<Bool>,
                                                        @ViewBuilder actions: @escaping () -> Actions,
                                                        @ViewBuilder message: @escaping () -> Message) -> some View {
        modifier(NeoDialogModifier(title: title, isPresented: isPresented, actions: actions, message: message))
    }
}

private struct NeoSheetPanel<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var dismissDisabled = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            let spacious = geometry.size.width >= 720 && geometry.size.height >= 540
            ZStack {
                Color.black.opacity(0.28).ignoresSafeArea()
                    .onTapGesture { if !dismissDisabled { dismiss() } }
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        Button { dismiss() } label: { Label("Close", systemImage: "xmark") }
                            .buttonStyle(NeoPanelButtonStyle())
                            .disabled(dismissDisabled)
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier("neo.sheet.close")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Neo.surface)
                    Divider()
                    content()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onPreferenceChange(NeoDismissDisabledKey.self) { dismissDisabled = $0 }
                }
                .frame(width: spacious ? min(760, geometry.size.width - 48) : geometry.size.width,
                       height: spacious ? min(900, geometry.size.height - 48) : geometry.size.height)
                .background(Neo.surface)
                .clipShape(RoundedRectangle(cornerRadius: spacious ? 18 : 0))
                .overlay(RoundedRectangle(cornerRadius: spacious ? 18 : 0).stroke(Neo.separator, lineWidth: 1))
                .shadow(color: .black.opacity(spacious ? 0.16 : 0), radius: 24, y: 8)
                .accessibilityAddTraits(.isModal)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A registration owns its dialog for precisely the lifetime of its source
/// view. Rendering is hoisted to the scene's overlay host to escape clipping
/// and block navigation/toolbar interactions behind a modal dialog.
private struct NeoDialogModifier<Actions: View, Message: View>: ViewModifier {
    let title: Text
    @Binding var isPresented: Bool
    let actions: () -> Actions
    let message: () -> Message
    @Environment(\.neoOverlayCoordinator) private var coordinator
    @Environment(\.self) private var environment
    @State private var owner = UUID()

    func body(content: Content) -> some View {
        content.onChange(of: isPresented, initial: true) { _, value in
            if value {
                coordinator?.presentDialog(owner: owner, environment: environment, content: AnyView(
                    NeoDialogPanel(title: title, actions: actions, message: message) {
                        isPresented = false; coordinator?.closeDialog(owner: owner)
                    }
                ))
            } else { coordinator?.closeDialog(owner: owner) }
        }
        .onDisappear { coordinator?.closeDialog(owner: owner) }
    }
}

private struct NeoDialogPanel<Actions: View, Message: View>: View {
    let title: Text
    let actions: () -> Actions
    let message: () -> Message
    let close: () -> Void
    @AccessibilityFocusState private var titleFocused: Bool
    @State private var contentHeight: CGFloat = 280

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.32).ignoresSafeArea().accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 12) {
                            title.font(.headline).accessibilityAddTraits(.isHeader)
                                .accessibilityFocused($titleFocused)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button(role: .cancel, action: close) { Image(systemName: "xmark") }
                                .buttonStyle(NeoControlStyle())
                                .keyboardShortcut(.cancelAction)
                                .accessibilityLabel(Text("Dismiss"))
                                .accessibilityIdentifier("neo.dialog.dismiss")
                        }
                        message().font(.body).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 8) { actions() }
                            .buttonStyle(NeoDialogActionStyle(close: close))
                            .environment(\.neoControlDidActivate, close)
                    }
                    .padding(24)
                    .textFieldStyle(NeoTextFieldStyle()).toggleStyle(NeoSwitchStyle())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: NeoDialogHeightKey.self, value: proxy.size.height)
                    })
                }
                .scrollBounceBehavior(.basedOnSize)
                .onPreferenceChange(NeoDialogHeightKey.self) { contentHeight = $0 }
                .frame(width: min(440, max(240, geometry.size.width - 32)),
                       height: min(max(120, geometry.size.height - 32), contentHeight))
                .background(Neo.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Neo.separator, lineWidth: 1))
                .shadow(color: .black.opacity(0.2), radius: 24, y: 8)
                .accessibilityAddTraits(.isModal)
                .onKeyPress(.escape) { close(); return .handled }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.onAppear { titleFocused = true }
    }
}

private struct NeoDialogHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 280
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct NeoDialogActionStyle: PrimitiveButtonStyle {
    var close: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) {
            // Actions often read the optional model that drives isPresented.
            // Run them before closing, which may clear that model in its setter.
            configuration.trigger(); close()
        } label: { configuration.label.frame(maxWidth: .infinity, alignment: .leading) }
        .buttonStyle(NeoPanelButtonStyle())
    }
}

struct NeoPanelButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        NeoPanelButtonFace(configuration: configuration, enabled: enabled)
    }
}

private struct NeoPanelButtonFace: View {
    let configuration: ButtonStyleConfiguration
    let enabled: Bool
    @State private var hovered = false
    @Environment(\.isFocused) private var focused
    var body: some View {
        configuration.label.font(.body)
            .foregroundStyle(configuration.role == .destructive ? Color.red : Neo.accent)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(configuration.isPressed || hovered ? Neo.inset : Neo.surface)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? Neo.accent : Neo.separator, lineWidth: focused ? 2 : 1))
            .contentShape(Rectangle()).opacity(enabled ? 1 : 0.45)
            .onHover { hovered = $0 }
    }
}
