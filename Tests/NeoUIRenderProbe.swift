import SwiftUI
import UIKit
import Combine

// Only the host palette is supplied. The runner compiles every shipping UI
// framework source and the real split-layout environment alongside this probe.
enum Neo {
    static let accent = Color(uiColor: .systemBlue)
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let inset = Color(uiColor: .tertiarySystemGroupedBackground)
    static let separator = Color(uiColor: .separator)
}

@MainActor
private final class ProbeModel: ObservableObject {
    @Published var folder: Int?
    @Published var mode = 0
    @Published var toggle = false
    @Published var value = 0.25
    @Published var search = ""
    @Published var title = "Initial title"
    @Published var typeSize = DynamicTypeSize.large
    @Published var status = "Checking controls…"
    @Published var optionalTags: [String] = []
    @Published var modeTags: [Int] = []
    @Published var sections: [String] = []
    @Published var commandIDs: [String] = []
    weak var window: UIWindow?
    private var started = false

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }
    func run(focus: () -> Void, clearFocus: () -> Void) async {
        guard !started else { return }; started = true
        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ message: String) throws {
            guard value() else { throw Failure(description: message) }
            checks += 1
        }
        func settle() async { try? await Task.sleep(for: .milliseconds(800)) }
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        await settle()
        var output: String
        do {
            try expect(optionalTags == ["nil", "7", "8", "9"], "Optional picker tags: \(optionalTags)")
            try expect(modeTags == [0, 1], "ForEach picker tags: \(modeTags)")
            try expect(sections == ["6:1:1", "2:1:1"], "Section content/header/footer decomposition: \(sections)")
            try expect(commandIDs.contains("probe.active") && !commandIDs.contains("probe.inactive"),
                       "Inactive command scopes: \(commandIDs)")
            guard let window else { throw Failure(description: "No rendered probe window") }
            let initialSliders = descendants(window).compactMap { $0 as? UISlider }
            try expect(initialSliders.count == 2, "Expected two rendered sliders, found \(initialSliders.count)")
            try expect(initialSliders.filter(\.isEnabled).count == 1, "Disabled modifier must disable UIKit slider")
            try expect(initialSliders.allSatisfy { $0.thumbImage(for: .normal) != nil }, "Opaque custom slider thumb artwork")
            try expect(initialSliders.allSatisfy { $0.bounds.width >= 80 && $0.bounds.height >= 44 }, "Slider target/layout size")
            folder = 8; mode = 1; toggle = true; value = 0.75; search = "calculus"; title = "Updated title"
            await settle()
            let views = descendants(window)
            let sliders = views.compactMap { $0 as? UISlider }
            try expect(sliders.first(where: \.isEnabled).map { abs($0.value - 0.75) < 0.001 } == true,
                       "Programmatic slider binding must reach UIKit")
            let fields = views.compactMap { $0 as? UITextField }
            try expect(fields.contains { $0.text == "calculus" }, "Search binding reaches native text input")
            guard let titleField = fields.first(where: { $0.text == "Updated title" }) else {
                throw Failure(description: "Styled title binding did not reach native text input")
            }
            checks += 1
            focus(); await settle()
            try expect(titleField.isFirstResponder, "Feature FocusState must survive custom TextFieldStyle")
            clearFocus(); await settle()
            try expect(!titleField.isFirstResponder, "Feature can relinquish text focus")
            let normalFontSize = titleField.font?.pointSize ?? 0
            typeSize = .accessibility3; await settle()
            try expect((titleField.font?.pointSize ?? 0) > normalFontSize, "Accessibility Type must scale the actual native text field font")
            try expect(titleField.bounds.width > 0 && titleField.bounds.width <= window.bounds.width,
                       "Scaled text input remains within the available window width")
            typeSize = .large; await settle()
            output = "PASS: \(checks) runtime control, tag, section, binding, focus and layout checks"
            status = "Controls verified · Pages → Canvas · Folder 8"
        } catch {
            output = "FAIL: \(error)"; status = output
        }
        // Allow the final screenshot state to render before signalling runner.
        await settle()
        try? output.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
    }
}

private struct ProbeWindowReader: UIViewRepresentable {
    let model: ProbeModel
    func makeUIView(context: Context) -> Reader { Reader(model: model) }
    func updateUIView(_ view: Reader, context: Context) {}
    final class Reader: UIView {
        weak var model: ProbeModel?
        init(model: ProbeModel) { self.model = model; super.init(frame: .zero); isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { fatalError() }
        override func didMoveToWindow() { super.didMoveToWindow(); model?.window = window }
    }
}

@MainActor
private struct ControlsProbe: View {
    @StateObject private var model = ProbeModel()
    @FocusState private var titleFocused: Bool
    @ViewBuilder private var folderOptions: some View {
        Text("No folder").tag(nil as Int?)
        Text("Folder 7").tag(Optional(7))
        ForEach([8, 9], id: \.self) { Text("Folder \($0)").tag(Optional($0)) }
    }
    @ViewBuilder private var modeOptions: some View {
        ForEach([0, 1], id: \.self) { Text($0 == 0 ? "Pages" : "Canvas").tag($0) }
    }
    @ViewBuilder private var controls: some View {
        Section {
            NeoSearchField(text: $model.search, prompt: "Search notes")
            NeoPicker("Folder", selection: $model.folder) { folderOptions }
            NeoPicker("Layout", selection: $model.mode) { modeOptions }.neoPickerStyle(.segmented)
            NeoToggle("Automatic calculations", isOn: $model.toggle)
            TextField("Notebook title", text: $model.title).focused($titleFocused)
            NeoSlider(value: $model.value, in: 0...1, step: 0.05).accessibilityLabel("Pen opacity")
        } header: { Text("Notebook controls") } footer: { Text("Opaque surfaces · native text input · shared controls") }
        Section {
            NeoToggle("Unavailable feature", isOn: .constant(false)).disabled(true)
            NeoSlider(value: .constant(0.33), in: 0...1).disabled(true).accessibilityLabel("Unavailable slider")
        } header: { Text("Disabled controls") } footer: { Text("These controls must not accept editing.") }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Neo UI").font(.largeTitle.weight(.bold))
                Text(model.status).font(.callout).foregroundStyle(.secondary)
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading).background(Neo.surface)
            NeoForm { controls }
        }
        .background(ProbeWindowReader(model: model))
        .background {
            Group(subviews: folderOptions) { options in
                let tags = options.map { option -> String in
                    switch option.containerValues.tag(for: Int?.self) {
                    case .some(.none): return "nil"
                    case .some(.some(let value)): return String(value)
                    case .none: return "missing"
                    }
                }
                Color.clear.task(id: tags) { model.optionalTags = tags }
            }.frame(width: 0, height: 0)
            Group(subviews: modeOptions) { options in
                let tags = options.compactMap { $0.containerValues.tag(for: Int.self) }
                Color.clear.task(id: tags) { model.modeTags = tags }
            }.frame(width: 0, height: 0)
            Group(sections: controls) { sections in
                let counts = sections.map { "\($0.content.count):\($0.header.count):\($0.footer.count)" }
                Color.clear.task(id: counts) { model.sections = counts }
            }.frame(width: 0, height: 0)
            Color.clear.neoCommands([NeoCommand(id: "probe.active", title: "Active", key: "q", action: {})])
            Color.clear.neoCommands([NeoCommand(id: "probe.inactive", title: "Inactive", key: "q", action: {})])
                .environment(\.neoCommandsEnabled, false)
        }
        .overlayPreferenceValue(NeoCommandPreference.self) { commands in
            let ids = NeoCommand.resolved(commands).map(\.id)
            Color.clear.frame(width: 0, height: 0).task(id: ids) { model.commandIDs = ids }
        }
        .dynamicTypeSize(model.typeSize)
        .neoUIRoot()
        .task { await model.run(focus: { titleFocused = true }, clearFocus: { titleFocused = false }) }
    }
}

@main struct NeoUIRenderProbeApp: App {
    var body: some Scene { WindowGroup { ControlsProbe() } }
}
