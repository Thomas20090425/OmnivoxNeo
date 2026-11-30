import SwiftUI

/// A page contains only real registered apps. The capacity follows this window,
/// so a compact outer display and a wide inner display share the same launcher.
struct NeoAppLauncherGrid: View {
    let apps: [NeoAppRegistration]
    let onOpen: (NeoAppRegistration) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var labelHeight = 34
    @State private var selectedPage = 0

    var body: some View {
        GeometryReader { geometry in
            let metrics = metrics(for: geometry.size)
            let pageCount = max(1, (apps.count + metrics.capacity - 1) / metrics.capacity)
            VStack(spacing: 0) {
                #if os(iOS)
                TabView(selection: $selectedPage) {
                    ForEach(0..<pageCount, id: \.self) { page in
                        pageContent(page, metrics: metrics)
                            .tag(page)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                #else
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(0..<pageCount, id: \.self) { page in
                            pageContent(page, metrics: metrics)
                                .frame(width: geometry.size.width)
                                .id(page)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: Binding<Int?>(
                    get: { selectedPage },
                    set: { if let page = $0 { selectedPage = page } }
                ))
                #endif

                pageControl(count: pageCount)
                    .padding(.top, 12)
                    .padding(.bottom, 18)
            }
            .onChange(of: pageCount) { _, count in
                selectedPage = min(selectedPage, count - 1)
            }
        }
    }

    private func pageContent(_ page: Int, metrics: Metrics) -> some View {
        let first = page * metrics.capacity
        let pageApps = Array(apps.dropFirst(first).prefix(metrics.capacity))
        return ScrollView(.vertical) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: metrics.columns),
                alignment: .leading,
                spacing: 26
            ) {
                ForEach(pageApps) { app in
                    Button { onOpen(app) } label: {
                        VStack(spacing: 9) {
                            NeoAppLauncherIcon(manifest: app.manifest, size: metrics.iconSize)
                                .overlay(alignment: .bottomTrailing) {
                                    if !app.manifest.supportsCurrentDevice {
                                        Image(systemName: "lock.fill")
                                            .font(.caption2.weight(.semibold))
                                            .padding(5)
                                            .background(Neo.surface, in: Circle())
                                    }
                                }
                            Text(app.manifest.name)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: labelHeight, alignment: .top)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NeoControlStyle())
                    .disabled(!app.manifest.supportsCurrentDevice)
                    .opacity(app.manifest.supportsCurrentDevice ? 1 : 0.48)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(app.manifest.name)
                    .accessibilityHint(app.manifest.supportsCurrentDevice
                        ? app.manifest.summary
                        : NeoAppStrings.text("Unavailable on this device"))
                    .help(app.manifest.supportsCurrentDevice
                        ? app.manifest.summary
                        : NeoAppStrings.text("Unavailable on this device"))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .frame(maxWidth: metrics.contentWidth)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func pageControl(count: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { page in
                Button {
                    if reduceMotion {
                        selectedPage = page
                    } else {
                        withAnimation(.snappy(duration: 0.28)) { selectedPage = page }
                    }
                } label: {
                    Circle()
                        .fill(selectedPage == page ? Color.primary : Color.primary.opacity(0.22))
                        .frame(width: 7, height: 7)
                        .frame(width: 30, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NeoControlStyle())
                .accessibilityLabel(String(
                    format: NeoAppStrings.text("Page %d of %d"),
                    locale: AppLanguageStore.shared.locale,
                    page + 1, count
                ))
                .accessibilityAddTraits(selectedPage == page ? .isSelected : [])
            }
        }
        .padding(.horizontal, 7)
        .background(Neo.surface, in: Capsule())
        .accessibilityElement(children: .contain)
    }

    private func metrics(for size: CGSize) -> Metrics {
        let contentWidth = min(max(size.width, 1), 920)
        let minimumCellWidth: CGFloat = dynamicTypeSize.isAccessibilitySize ? 132 : 68
        let columns = max(1, min(6, Int((max(1, contentWidth - 40) + 12) / (minimumCellWidth + 12))))
        let cellWidth = max(1, (contentWidth - 40 - CGFloat(columns - 1) * 12) / CGFloat(columns))
        let iconSize = min(76, max(64, cellWidth - 4))
        let cellHeight = iconSize + 9 + labelHeight
        let rows = max(1, min(5, Int(max(1, size.height - 66) / (cellHeight + 26))))
        return Metrics(columns: columns, capacity: columns * rows, iconSize: iconSize, contentWidth: contentWidth)
    }

    private struct Metrics {
        let columns: Int
        let capacity: Int
        let iconSize: CGFloat
        let contentWidth: CGFloat
    }
}

/// App artwork stays a square asset. New artwork needs no launcher changes.
struct NeoAppLauncherIcon: View {
    let manifest: NeoAppManifest
    let size: CGFloat

    var body: some View {
        Group {
            if let assetName = manifest.iconAssetName {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: manifest.symbolName)
                        .font(.system(size: size * 0.43, weight: .medium))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.1), radius: 1, y: 1)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
        .accessibilityHidden(true)
    }

    private var colors: [Color] {
        switch manifest.id {
        case "neo.focus": [Color(red: 1, green: 0.72, blue: 0.27), Color(red: 0.92, green: 0.33, blue: 0.14)]
        case "neo.documents": [Color(red: 0.28, green: 0.67, blue: 1), Color(red: 0.12, green: 0.31, blue: 0.83)]
        default: [Color(red: 0.62, green: 0.46, blue: 0.95), Color(red: 0.33, green: 0.23, blue: 0.73)]
        }
    }
}

