import SwiftUI
import UIKit
import Vision

@MainActor final class Recorder {
    static let shared = Recorder()
    var environments: [String: Bool] = [:]
    var commands: [String] = []
    var stages: [[String: Any]] = []
    var tokens: [String: String] = [:]
    var directory: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    func capture(_ stage: String) {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)!
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? image.pngData()?.write(to: directory.appendingPathComponent(stage + ".png"))
        let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image.cgImage!, options: [:]).perform([request])
        let words = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        let lines: [[String: Any]] = request.results?.compactMap { result in
            guard let text = result.topCandidates(1).first?.string else { return nil }
            return ["text": text, "y": result.boundingBox.midY]
        } ?? []
        var nav: UINavigationController?
        func find(_ controller: UIViewController?) {
            guard let controller else { return }
            if let controller = controller as? UINavigationController { nav = controller }
            for child in controller.children { find(child) }
        }
        find(window.rootViewController)
        stages.append(["stage": stage, "environment": environments, "commands": commands, "words": words, "lines": lines,
                       "nativePopGestureEnabled": nav?.interactivePopGestureRecognizer?.isEnabled ?? false,
                       "tokens": tokens])
        if let data = try? JSONSerialization.data(withJSONObject: stages, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: directory.appendingPathComponent("result.json"))
        }
    }
}
struct ProbePage: View {
    let tag: String
    @Environment(\.neoCommandsEnabled) private var enabled
    var body: some View {
        VStack { Text(tag.uppercased() + " CONTENT").font(.title); Text(enabled ? "COMMANDS ENABLED" : "COMMANDS DISABLED") }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: enabled, initial: true) { _, value in Recorder.shared.environments[tag] = value }
            .neoCommands([NeoCommand(id: "feature." + tag, title: tag, key: "n", action: {})])
    }
}
struct ProbeRoot: View {
    let completed: () -> Void
    @State private var path: [Int] = []
    @State private var title = "ROOT HEADING"
    @State private var hidden = false
    var body: some View {
        NeoNavigationStack(path: $path) {
            ProbePage(tag: "root")
                .neoNavigationTitle(Text(verbatim: title))
                .neoNavigationBarTitleDisplayMode(.large)
                .neoToolbar { NeoToolbarItem(placement: .primaryAction) { Button("ROOT ACTION") {} } }
                .neoToolbarTitleMenu { Button("TITLE MENU ITEM") {} }
                .neoNavigationChromeHidden(hidden)
                .neoNavigationDestination(for: Int.self) { _ in
                    ProbePage(tag: "detail")
                        .neoNavigationTitle("DETAIL HEADING")
                        .neoNavigationBarTitleDisplayMode(.inline)
                        .neoToolbar { NeoToolbarItem(placement: .primaryAction) { Button("DETAIL ACTION") {} } }
                }
        }
        .overlayPreferenceValue(NeoCommandPreference.self) { values in
            let ids = NeoCommand.resolved(values).map(\.id).sorted()
            Color.clear.frame(width: 0, height: 0).task(id: ids) { Recorder.shared.commands = ids }
        }
        .task {
            try? await Task.sleep(for: .seconds(2))
            Recorder.shared.capture("root")
            title = "UPDATED HEADING"
            try? await Task.sleep(for: .seconds(1))
            Recorder.shared.capture("updated")
            hidden = true
            try? await Task.sleep(for: .seconds(1))
            Recorder.shared.capture("hidden")
            hidden = false
            path.append(1)
            try? await Task.sleep(for: .seconds(2))
            Recorder.shared.capture("detail")
            path.removeAll()
            try? await Task.sleep(for: .seconds(2))
            Recorder.shared.capture("returned")
            completed()
        }
    }
}
struct ProbeTabPage: View {
    let tag: Int
    @State private var token = UUID()
    @Environment(\.neoCommandsEnabled) private var enabled
    var body: some View {
        Text(tag == 0 ? "ALPHA CONTENT" : "BETA CONTENT").font(.title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .wantsFullWidth(tag == 0)
            .onChange(of: enabled, initial: true) { _, value in
                Recorder.shared.environments["tab.\(tag)"] = value
                Recorder.shared.tokens["tab.\(tag)"] = token.uuidString
            }
            .neoCommands([NeoCommand(id: "tab.feature.\(tag)", title: "Tab Feature", key: "n", action: {})])
    }
}
struct TabsProbe: View {
    @State private var selection = 0
    var body: some View {
        NeoTabScaffold(selection: $selection, items: [
            NeoTabItem(id: 0, title: "Tab Alpha", symbol: "house"),
            NeoTabItem(id: 1, title: "Tab Beta", symbol: "envelope")
        ]) { tag in ProbeTabPage(tag: tag) }
        .overlayPreferenceValue(NeoCommandPreference.self) { values in
            let ids = NeoCommand.resolved(values).map(\.id).sorted()
            Color.clear.frame(width: 0, height: 0).task(id: ids) { Recorder.shared.commands = ids }
        }
        .task {
            try? await Task.sleep(for: .seconds(2))
            Recorder.shared.capture("alpha")
            selection = 1
            try? await Task.sleep(for: .seconds(2))
            Recorder.shared.capture("beta")
            selection = 0
            try? await Task.sleep(for: .seconds(2))
            Recorder.shared.capture("alphaReturned")
            try? "complete".write(to: Recorder.shared.directory.appendingPathComponent("complete.txt"), atomically: true, encoding: .utf8)
        }
    }
}
struct ProbeSuite: View {
    @State private var navigationDone = false
    var body: some View {
        Group {
            if navigationDone { TabsProbe() }
            else { ProbeRoot { navigationDone = true } }
        }.neoUIRoot()
    }
}
@main struct NavigationProbe: App { var body: some Scene { WindowGroup { ProbeSuite() } } }
