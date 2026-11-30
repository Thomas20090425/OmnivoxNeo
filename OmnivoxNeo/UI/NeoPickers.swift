import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum NeoPickerPresentation { case automatic, menu, segmented, wheel, inline, navigationLink }
private struct NeoPickerPresentationKey: EnvironmentKey { static let defaultValue = NeoPickerPresentation.automatic }
extension EnvironmentValues {
    var neoPickerPresentation: NeoPickerPresentation {
        get { self[NeoPickerPresentationKey.self] }
        set { self[NeoPickerPresentationKey.self] = newValue }
    }
}
extension View {
    func neoPickerStyle(_ style: NeoPickerPresentation) -> some View { environment(\.neoPickerPresentation, style) }
}

/// Uses the public iOS18 subview/tag API, so feature code retains normal
/// SwiftUI `ForEach` and `.tag`, including optional selections.
struct NeoPicker<Selection: Hashable, Content: View, Label: View>: View {
    @Binding var selection: Selection
    let content: Content
    let label: Label
    @Environment(\.neoPickerPresentation) private var presentation
    init(selection: Binding<Selection>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        _selection = selection; self.content = content(); self.label = label()
    }
    var body: some View {
        Group(subviews: content) { options in
            if presentation == .segmented || presentation == .inline {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { optionButtons(options) }
                    VStack(alignment: .leading, spacing: 4) { optionButtons(options) }
                }
                .padding(4).background(Neo.inset, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .contain).accessibilityLabel(Text("Selection"))
            } else {
                NeoMenu {
                    optionButtons(options)
                } label: {
                    HStack(spacing: 10) {
                        label
                        Spacer(minLength: 8)
                        ForEach(options) { option in
                            if let tag = option.containerValues.tag(for: Selection.self), tag == selection {
                                option.foregroundStyle(.secondary)
                            }
                        }
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }.frame(minHeight: NeoMetrics.target)
                }
            }
        }
    }
    @ViewBuilder private func optionButtons(_ options: SubviewsCollection) -> some View {
        ForEach(options) { option in
            if let tag = option.containerValues.tag(for: Selection.self) {
                Button { selection = tag } label: {
                    HStack(spacing: 8) {
                        option
                        if presentation != .segmented { Spacer(minLength: 8) }
                        if tag == selection { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                    }
                    .frame(maxWidth: .infinity, minHeight: NeoMetrics.target)
                    .padding(.horizontal, 8)
                    .background(tag == selection ? Neo.surface : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(NeoControlStyle())
                .accessibilityAddTraits(tag == selection ? .isSelected : [])
            }
        }
    }
}
extension NeoPicker where Label == Text {
    init(_ title: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
    @_disfavoredOverload init(_ title: String, selection: Binding<Selection>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
}

struct NeoSlider: View {
    @FocusState private var focused: Bool
    @Binding var value: Double
    var bounds: ClosedRange<Double>
    var step: Double?
    var editing: (Bool) -> Void
    var label: AnyView = AnyView(EmptyView())
    var minimum: AnyView = AnyView(EmptyView())
    var maximum: AnyView = AnyView(EmptyView())
    init(value: Binding<Double>, in bounds: ClosedRange<Double> = 0...1, step: Double? = nil, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        _value = value; self.bounds = bounds; self.step = step; editing = onEditingChanged
    }
    init<L: View, A: View, B: View>(value: Binding<Double>, in bounds: ClosedRange<Double> = 0...1, step: Double? = nil,
                                   onEditingChanged: @escaping (Bool) -> Void = { _ in },
                                   @ViewBuilder label: () -> L, @ViewBuilder minimumValueLabel: () -> A,
                                   @ViewBuilder maximumValueLabel: () -> B) {
        self.init(value: value, in: bounds, step: step, onEditingChanged: onEditingChanged)
        self.label = AnyView(label()); minimum = AnyView(minimumValueLabel()); maximum = AnyView(maximumValueLabel())
    }
    var body: some View {
        HStack(spacing: 8) {
            minimum
            #if os(iOS)
            NeoSliderBridge(value: $value, bounds: bounds, step: step, editing: editing)
                .frame(minWidth: 80, minHeight: 44).accessibilityLabel(Text("Value"))
            #else
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Neo.separator).frame(height: 4)
                    Capsule().fill(Neo.accent).frame(width: max(0, geometry.size.width * fraction), height: 4)
                    Circle().fill(Neo.surface).overlay(Circle().strokeBorder(Neo.accent, lineWidth: 2))
                        .frame(width: 24, height: 24).offset(x: max(0, (geometry.size.width - 24) * fraction))
                }
                .frame(height: 44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    editing(true); setFraction(event.location.x / max(1, geometry.size.width))
                }.onEnded { _ in editing(false) })
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(.leftArrow) { adjust(-1); return .handled }
                .onKeyPress(.rightArrow) { adjust(1); return .handled }
            }.frame(height: 44)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Neo.accent : .clear, lineWidth: 2).allowsHitTesting(false))
            .accessibilityElement().accessibilityLabel(Text("Value")).accessibilityValue(value.formatted())
            .accessibilityAdjustableAction { direction in adjust(direction == .increment ? 1 : -1) }
            #endif
            maximum
        }
    }
    private var fraction: Double { min(1, max(0, (value - bounds.lowerBound) / max(0.000001, bounds.upperBound - bounds.lowerBound))) }
    private func setFraction(_ fraction: Double) {
        let raw = bounds.lowerBound + min(1, max(0, fraction)) * (bounds.upperBound - bounds.lowerBound)
        let increment = step ?? (bounds.upperBound - bounds.lowerBound) / 100
        value = min(bounds.upperBound, max(bounds.lowerBound, increment > 0 ? bounds.lowerBound + ((raw - bounds.lowerBound) / increment).rounded() * increment : raw))
    }
    private func adjust(_ direction: Double) { setFraction(fraction + direction * (step ?? (bounds.upperBound - bounds.lowerBound) / 100) / max(0.000001, bounds.upperBound - bounds.lowerBound)) }
}
#if os(iOS)
private struct NeoSliderBridge: UIViewRepresentable {
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    let step: Double?
    let editing: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        // Supplying opaque custom artwork prevents automatic glass thumbs.
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image { ctx in
            UIColor.systemBackground.setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: 2, y: 2, width: 24, height: 24))
            UIColor.label.setStroke(); ctx.cgContext.setLineWidth(1.5); ctx.cgContext.strokeEllipse(in: CGRect(x: 2, y: 2, width: 24, height: 24))
        }
        slider.setThumbImage(thumb, for: .normal); slider.setThumbImage(thumb, for: .highlighted)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.began), for: .touchDown)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.ended), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISlider, context: Context) -> CGSize? {
        // A SwiftUI frame alone leaves the UIKit control at its 31pt intrinsic
        // height. Size the actual responder/hit region to the shared target.
        CGSize(width: max(80, proposal.width ?? 160), height: NeoMetrics.target)
    }
    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.parent = self
        slider.isEnabled = context.environment.isEnabled
        slider.minimumValue = Float(bounds.lowerBound); slider.maximumValue = Float(bounds.upperBound)
        if !slider.isTracking { slider.value = Float(value) }
        slider.minimumTrackTintColor = UIColor(Neo.accent); slider.maximumTrackTintColor = .separator
    }
    final class Coordinator: NSObject {
        var parent: NeoSliderBridge
        init(_ parent: NeoSliderBridge) { self.parent = parent }
        @objc func changed(_ slider: UISlider) {
            let raw = Double(slider.value)
            let value = parent.step.flatMap { $0 > 0 ? parent.bounds.lowerBound + ((raw - parent.bounds.lowerBound) / $0).rounded() * $0 : nil } ?? raw
            parent.value = min(parent.bounds.upperBound, max(parent.bounds.lowerBound, value)); slider.value = Float(parent.value)
        }
        @objc func began() { parent.editing(true) }
        @objc func ended() { parent.editing(false) }
    }
}
#endif

struct NeoColorPicker: View {
    let title: String
    @Binding var selection: Color
    var supportsOpacity = true
    @State private var showing = false
    @State private var hex = ""
    @Environment(\.self) private var environment
    init(_ title: String, selection: Binding<Color>, supportsOpacity: Bool = true) { self.title = title; _selection = selection; self.supportsOpacity = supportsOpacity }
    var body: some View {
        Button { hex = currentHex; showing = true } label: {
            HStack { Text(title); Spacer(); RoundedRectangle(cornerRadius: 6).fill(selection).frame(width: 30, height: 30).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Neo.separator)) }
        }
        .neoSheet(isPresented: $showing) {
            NeoNavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
                            ForEach(Self.palette, id: \.self) { code in
                                Button { apply(code) } label: {
                                    RoundedRectangle(cornerRadius: 10).fill(Self.color(code) ?? .clear).frame(height: 44)
                                        .overlay { if hex.uppercased() == code { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .black) } }
                                }.accessibilityLabel(Text("Color #\(code)"))
                            }
                        }
                        TextField("Hex Color", text: $hex).onSubmit { apply(hex) }
                        Button("Apply Color") { apply(hex) }.disabled(Self.color(hex) == nil)
                        channel("Red", keyPath: \.red); channel("Green", keyPath: \.green); channel("Blue", keyPath: \.blue)
                        if supportsOpacity { channel("Opacity", keyPath: \.opacity) }
                    }.padding(20)
                }
                .neoNavigationTitle(title)
                .neoToolbar { NeoToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } } }
            }
        }
    }
    private static let palette = ["222538", "FFFFFF", "A6A6A6", "000000", "2865D9", "6859C9", "A249B8", "DB4670", "D44832", "D17625", "C7A120", "4F7D37", "13836A", "217F9C", "785743", "E7D6B9"]
    private var resolved: Color.Resolved { selection.resolve(in: environment) }
    private var currentHex: String { String(format: "%02X%02X%02X", Int(resolved.red * 255), Int(resolved.green * 255), Int(resolved.blue * 255)) }
    private func channel(_ title: LocalizedStringKey, keyPath: WritableKeyPath<Color.Resolved, Float>) -> some View {
        VStack(alignment: .leading) {
            Text(title)
            NeoSlider(value: Binding(get: { Double(resolved[keyPath: keyPath]) }, set: { value in
                var rgba = resolved; rgba[keyPath: keyPath] = Float(value)
                selection = Color(.sRGB, red: Double(rgba.red), green: Double(rgba.green), blue: Double(rgba.blue), opacity: Double(rgba.opacity)); hex = currentHex
            }), in: 0...1, step: 1 / 255)
        }
    }
    private func apply(_ string: String) { if let color = Self.color(string) { selection = color; hex = currentHex } }
    private static func color(_ string: String) -> Color? {
        let clean = string.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard clean.count == 6, let value = UInt32(clean, radix: 16) else { return nil }
        return Color(.sRGB, red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}
