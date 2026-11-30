import SwiftUI

/// Native list supplies scrolling, row reuse, selection and accessibility. All
/// visible rows/controls and their opaque surfaces are owned by feature views.
/// A plain style avoids OS-owned navigation or floating grouped chrome.
struct NeoList<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        List(content: content)
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Neo.canvas)
            .buttonStyle(NeoControlStyle())
    }
}

/// Custom section layout using iOS18's public section decomposition API.
/// Text controls keep their native responders and composition behavior.
struct NeoForm<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                ForEach(sections: content()) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        if !section.header.isEmpty {
                            VStack(alignment: .leading, spacing: 4) { ForEach(section.header) { $0 } }
                                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).accessibilityAddTraits(.isHeader)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(section.content.enumerated()), id: \.element.id) { index, row in
                                if index > 0 { Rectangle().fill(Neo.separator).frame(height: 0.5).padding(.leading, 12) }
                                row.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .background(Neo.surface, in: RoundedRectangle(cornerRadius: NeoMetrics.panelRadius))
                        .overlay(RoundedRectangle(cornerRadius: NeoMetrics.panelRadius).strokeBorder(Neo.separator, lineWidth: 0.5))
                        if !section.footer.isEmpty {
                            VStack(alignment: .leading, spacing: 4) { ForEach(section.footer) { $0 } }
                                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 12)
                        }
                    }
                }
            }
            .frame(maxWidth: NeoMetrics.readableWidth)
            .padding(16).frame(maxWidth: .infinity)
        }
        .background(Neo.canvas)
        .buttonStyle(NeoControlStyle()).toggleStyle(NeoSwitchStyle()).textFieldStyle(NeoTextFieldStyle())
    }
}
