import SwiftUI

struct NeoTabItem<ID: Hashable>: Identifiable {
    var id: ID
    var title: String
    var symbol: String
    var badge = 0
}

/// A scene-local tab deck retains visited routes/stores while keeping their
/// controls, accessibility elements and commands out of the active focus tree.
struct NeoTabScaffold<ID: Hashable, Content: View>: View {
    @Binding var selection: ID
    let items: [NeoTabItem<ID>]
    @ViewBuilder let content: (ID) -> Content
    @State private var visited: Set<ID> = []
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fullWidthRequests: [ID: Bool] = [:]

    private var hidesTabs: Bool { fullWidthRequests[selection] ?? false }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ForEach(items.filter { $0.id == selection || visited.contains($0.id) }) { item in
                    content(item.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(selection == item.id ? 1 : 0)
                        .allowsHitTesting(selection == item.id)
                        .disabled(selection != item.id)
                        .accessibilityHidden(selection != item.id)
                        .environment(\.neoCommandsEnabled, selection == item.id)
                        .environment(\.prefersSplitLayout, geometry.size.width >= 900)
                        .onPreferenceChange(WantsFullWidthKey.self) { wants in
                            fullWidthRequests[item.id] = wants
                        }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !hidesTabs { tabBar }
            }
            .onChange(of: selection, initial: true) { _, value in
                visited.insert(value)
            }
        }
        .neoCommands(items.prefix(9).enumerated().map { index, item in
            NeoCommand(id: "tabs.\(index)", title: item.title, key: KeyEquivalent(Character(String(index + 1)))) {
                selection = item.id
            }
        })
    }
    private var tabBar: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Neo.separator).frame(height: 1)
            HStack(alignment: .center, spacing: 2) {
                ForEach(items) { item in
                    Button { selection = item.id } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 20, weight: .semibold))
                                .overlay(alignment: .topTrailing) {
                                    if item.badge > 0 {
                                        Text(item.badge > 99 ? "99+" : String(item.badge))
                                            .font(.caption2.weight(.bold)).foregroundStyle(.white)
                                            .padding(.horizontal, 4).frame(minHeight: 16)
                                            .background(Color.red, in: Capsule()).offset(x: 13, y: -7)
                                    }
                                }
                            Text(item.title).font(.caption.weight(selection == item.id ? .semibold : .regular))
                                .multilineTextAlignment(.center).lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                        }
                        .foregroundStyle(selection == item.id ? Neo.accent : .secondary)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .padding(.vertical, 4)
                        .background(selection == item.id ? Neo.inset : .clear, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(NeoControlStyle())
                    .accessibilityLabel(Text(item.title))
                    .accessibilityValue(item.badge > 0 ? Text("\(item.badge) unread") : Text(""))
                    .accessibilityAddTraits(selection == item.id ? .isSelected : [])
                    .help(item.title)
                }
            }
            .frame(maxWidth: 860).padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity)
        }.background(Neo.surface)
    }
}
