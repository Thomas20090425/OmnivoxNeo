import SwiftUI

/// Opaque app surfaces. The accent remains the student's per-profile choice.
/// No material, vibrancy, or system glass button style participates in this layer.
enum NeoMetrics {
    static let target: CGFloat = 44
    static let controlRadius: CGFloat = 10
    static let panelRadius: CGFloat = 18
    static let spacing: CGFloat = 12
    static let readableWidth: CGFloat = 760
}

enum NeoControlEmphasis { case quiet, secondary, primary, destructive }

struct NeoControlStyle: PrimitiveButtonStyle {
    var emphasis: NeoControlEmphasis = .quiet
    func makeBody(configuration: Configuration) -> some View {
        NeoControlBody(configuration: configuration, emphasis: emphasis)
    }
}

private struct NeoControlBody: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let emphasis: NeoControlEmphasis
    @Environment(\.isEnabled) private var enabled
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focused: Bool
    @State private var hovering = false
    @Environment(\.neoControlDidActivate) private var didActivate

    private var foreground: Color {
        if emphasis == .primary {
            let color = Neo.accent.resolve(in: environment)
            func channel(_ value: Float) -> Double {
                let value = Double(value); return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * channel(color.red) + 0.7152 * channel(color.green) + 0.0722 * channel(color.blue)
            return (1.05 / (luminance + 0.05)) >= 4.5 ? .white : .black
        }
        if emphasis == .destructive || configuration.role == .destructive { return .red }
        return .primary
    }
    private var background: Color {
        if emphasis == .primary { return Neo.accent }
        if hovering || focused || emphasis == .secondary { return Neo.inset }
        return .clear
    }
    var body: some View {
        Button(role: configuration.role, action: {
            configuration.trigger(); didActivate?()
        }) {
            configuration.label
                .padding(.horizontal, emphasis == .quiet ? 4 : 12)
                .frame(minWidth: NeoMetrics.target, minHeight: NeoMetrics.target)
                .foregroundStyle(foreground)
                .contentShape(RoundedRectangle(cornerRadius: NeoMetrics.controlRadius))
        }
        .buttonStyle(.plain)
        .background(background, in: RoundedRectangle(cornerRadius: NeoMetrics.controlRadius))
        .overlay {
            RoundedRectangle(cornerRadius: NeoMetrics.controlRadius)
                .strokeBorder(focused ? Neo.accent : (contrast == .increased && emphasis != .quiet ? Neo.separator : .clear), lineWidth: focused ? 3 : 1)
                .allowsHitTesting(false)
        }
        .focusable(interactions: .activate)
        .focused($focused)
        .neoMenuControl(focused: $focused)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .opacity(enabled ? 1 : 0.45)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}

struct NeoTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        NeoTextEntry { configuration.textFieldStyle(.plain) }
    }
}
private struct NeoTextEntry<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.isFocused) private var focused
    var body: some View {
        content()
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(minHeight: NeoMetrics.target)
            .background(Neo.inset, in: RoundedRectangle(cornerRadius: NeoMetrics.controlRadius))
            .overlay(RoundedRectangle(cornerRadius: NeoMetrics.controlRadius).strokeBorder(focused ? Neo.accent : Neo.separator, lineWidth: focused ? 2 : 1))
    }
}

struct NeoSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Neo.accent : Neo.separator)
                    Circle().fill(.white).padding(3)
                }
                .frame(width: 48, height: 29)
                .overlay { if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white).offset(x: -11) } }
                .accessibilityHidden(true)
            }
        }
        .buttonStyle(NeoControlStyle())
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(SwitchToggleStyle()) }
    }
}

struct NeoToggle<Label: View>: View {
    @Binding var isOn: Bool
    @ViewBuilder var label: () -> Label
    init(isOn: Binding<Bool>, @ViewBuilder label: @escaping () -> Label) { _isOn = isOn; self.label = label }
    var body: some View { Toggle(isOn: $isOn, label: label).toggleStyle(NeoSwitchStyle()) }
}
extension NeoToggle where Label == Text {
    init(_ title: LocalizedStringKey, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
    @_disfavoredOverload init(_ title: String, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
}

struct NeoSearchField: View {
    @Binding var text: String
    var prompt: Text = Text("Search")
    @FocusState private var focused: Bool
    init(text: Binding<String>, prompt: String) { _text = text; self.prompt = Text(prompt) }
    init(text: Binding<String>, prompt: Text = Text("Search")) { _text = text; self.prompt = prompt }
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("", text: $text, prompt: prompt).textFieldStyle(.plain).focused($focused)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel(Text("Clear Search"))
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 48)
        .background(Neo.inset, in: RoundedRectangle(cornerRadius: NeoMetrics.controlRadius))
        .overlay(RoundedRectangle(cornerRadius: NeoMetrics.controlRadius).strokeBorder(focused ? Neo.accent : Neo.separator, lineWidth: focused ? 2 : 1))
        .neoCommands([NeoCommand(id: "search.focus", title: "Search", key: "f", action: { focused = true })])
    }
}

private struct NeoCommandsEnabledKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    /// False for covered routes and inactive tabs; their commands never compete.
    var neoCommandsEnabled: Bool {
        get { self[NeoCommandsEnabledKey.self] }
        set { self[NeoCommandsEnabledKey.self] = newValue }
    }
}

struct NeoCommand: Identifiable {
    let id: String
    let title: String
    let key: KeyEquivalent
    var modifiers: EventModifiers = .command
    var isEnabled = true
    let action: () -> Void
    init(id: String, title: String, key: KeyEquivalent, modifiers: EventModifiers = .command,
         isEnabled: Bool = true, action: @escaping () -> Void) {
        self.id = id; self.title = title; self.key = key; self.modifiers = modifiers
        self.isEnabled = isEnabled; self.action = action
    }
    /// Deduplicate deterministically; the deeper/current feature wins.
    static func resolved(_ commands: [NeoCommand]) -> [NeoCommand] {
        var keys = Set<String>(), ids = Set<String>()
        return commands.reversed().filter {
            guard $0.isEnabled else { return false }
            let key = String($0.key.character) + ":" + String($0.modifiers.rawValue)
            return ids.insert($0.id).inserted && keys.insert(key).inserted
        }.reversed()
    }
}
struct NeoCommandPreference: PreferenceKey {
    static var defaultValue: [NeoCommand] { [] }
    static func reduce(value: inout [NeoCommand], nextValue: () -> [NeoCommand]) { value += nextValue() }
}
private struct NeoCommandsModifier: ViewModifier {
    @Environment(\.neoCommandsEnabled) private var enabled
    let commands: [NeoCommand]
    func body(content: Content) -> some View {
        content.transformPreference(NeoCommandPreference.self) { value in
            if enabled { value.insert(contentsOf: commands, at: 0) } else { value.removeAll() }
        }
    }
}
struct NeoCommandHost: ViewModifier {
    func body(content: Content) -> some View {
        content.overlayPreferenceValue(NeoCommandPreference.self) { commands in
            // Buttons use the normal responder/shortcut resolver. Text input
            // keeps native editing commands; we never intercept raw key events.
            ForEach(NeoCommand.resolved(commands)) { command in
                Button(command.title, action: command.action)
                    .keyboardShortcut(command.key, modifiers: command.modifiers)
                    .buttonStyle(.plain)
                    .frame(width: 0, height: 0).clipped().accessibilityHidden(true)
            }
        }
    }
}
extension View {
    func neoCommands(_ commands: [NeoCommand]) -> some View { modifier(NeoCommandsModifier(commands: commands)) }
    /// Install once per scene. Every modal installs a local host as well.
    func neoUIRoot() -> some View {
        self.buttonStyle(NeoControlStyle()).toggleStyle(NeoSwitchStyle())
            .textFieldStyle(NeoTextFieldStyle())
            .neoOverlayHost().modifier(NeoCommandHost())
    }
}
