import SwiftUI
import Combine

@MainActor
private final class NeoAppNavigationState: ObservableObject {
    @Published var moduleIsAtRoot = true
}

private struct NeoAppNavigationStateKey: EnvironmentKey {
    static let defaultValue: NeoAppNavigationState? = nil
}

private extension EnvironmentValues {
    var neoAppNavigationState: NeoAppNavigationState? {
        get { self[NeoAppNavigationStateKey.self] }
        set { self[NeoAppNavigationStateKey.self] = newValue }
    }
}

private struct NeoAppRootModifier: ViewModifier {
    let isRoot: Bool
    @Environment(\.neoAppNavigationState) private var navigation

    func body(content: Content) -> some View {
        content.onChange(of: isRoot, initial: true) { _, root in
            navigation?.moduleIsAtRoot = root
        }
    }
}

extension View {
    /// Modules with state-based editors identify their base page explicitly.
    /// Value-based NavigationLinks are additionally tracked by the shell path.
    func neoAppRoot(_ isRoot: Bool) -> some View {
        modifier(NeoAppRootModifier(isRoot: isRoot))
    }
}

/// Each launch owns an independent navigation tree. The launcher presents this
/// in a full-screen cover on iOS, so back gestures cannot reach the host tabs.
struct NeoAppRuntimeView: View {
    let registration: NeoAppRegistration
    @ObservedObject var context: NeoAppContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var path = NavigationPath()
    @StateObject private var navigation = NeoAppNavigationState()
    @State private var showsPermissions = false
    @State private var permissionError: String?
    @State private var dockGeometry = NeoAppDockGeometry()
    @AppStorage("neo-apps.close-haptics") private var closeHapticsEnabled = true

    private var isAtRoot: Bool { path.isEmpty && navigation.moduleIsAtRoot }

    var body: some View {
        NeoNavigationStack(path: $path) {
            registration.makeRoot(context)
                .environment(\.neoAppNavigationState, navigation)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isAtRoot { exitDock }
        }
        .neoInteractiveDismissDisabled(true)
        .neoSheet(isPresented: $showsPermissions) { permissions }
        .neoAlert(NeoAppStrings.text("Neo App Access"), isPresented: Binding(
            get: { context.pendingPermission != nil },
            // Buttons resolve the request; SwiftUI also sets false while
            // dismissing the alert and must not override Continue's decision.
            set: { _ in }
        )) {
            Button(NeoAppStrings.text("Continue")) { context.resolvePermission(allow: true) }
            Button(NeoAppStrings.text("Cancel"), role: .cancel) { context.resolvePermission(allow: false) }
        } message: {
            if let request = context.pendingPermission {
                Text(context.manifest.name + " · " + request.capability.title + "\n" + request.reason + "\n\n" + NeoAppStrings.text("Access applies only to this Neo App and this account. System permission may also be required."))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { context.cancelPendingPermission() }
        }
    }

    private var exitDock: some View {
        HStack(spacing: 2) {
            NeoAppHoldToCloseButton(
                hapticsEnabled: closeHapticsEnabled,
                isEnabled: !showsPermissions && context.pendingPermission == nil,
                action: closeApp
            )
            Divider().frame(height: 28)
            Button { showsPermissions = true } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .frame(width: 48, height: 52)
                    .contentShape(Circle())
            }
            .buttonStyle(NeoControlStyle())
            .accessibilityLabel(NeoAppStrings.text("App Permissions"))
        }
        .background(Neo.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: dockGeometry.availableWidth)
        .frame(maxWidth: .infinity, alignment: dockGeometry.alignsTrailing ? .trailing : .leading)
        .onGeometryChange(for: NeoAppDockGeometry.self) { proxy in
            #if os(iOS) && compiler(>=6.4)
            if #available(iOS 27.1, *),
               let division = proxy.reservedRegions(kind: .division).first {
                return NeoAppDockGeometry(width: proxy.size.width, division: division.frame)
            }
            #endif
            return NeoAppDockGeometry(width: proxy.size.width)
        } action: { dockGeometry = $0 }
    }

    private func closeApp() {
        guard isAtRoot, !showsPermissions, context.pendingPermission == nil else { return }
        context.close()
        dismiss()
    }

    private var permissions: some View {
        NeoNavigationStack{
            NeoList {
                Section {
                    ForEach(Array(context.manifest.capabilities).sorted { $0.rawValue < $1.rawValue }, id: \.self) { capability in
                        HStack {
                            Text(capability.title)
                            Spacer()
                            if capability == .documentImport {
                                Text("Selected Files Only", tableName: "NeoApps").foregroundStyle(.secondary)
                            } else if context.isGranted(capability) {
                                Button(NeoAppStrings.text("Revoke"), role: .destructive) {
                                    do { try context.revoke(capability) }
                                    catch { permissionError = error.localizedDescription }
                                }
                            } else {
                                Text("Not Allowed", tableName: "NeoApps").foregroundStyle(.secondary)
                            }
                        }
                    }
                    if context.manifest.capabilities.isEmpty {
                        Text("This app does not request device permissions.", tableName: "NeoApps")
                    }
                } footer: {
                    Text("Revoking access here affects this account’s Neo App. Device permission for OmniVox Neo is managed in system settings.", tableName: "NeoApps")
                }
                Section(NeoAppStrings.text("Neo Apps")) {
                    NeoToggle(NeoAppStrings.text("Close Button Haptics"), isOn: $closeHapticsEnabled)
                }
            }
            .neoNavigationTitle(NeoAppStrings.text("App Permissions"))
            .neoToolbar {
                NeoToolbarItem(placement: .confirmationAction) {
                    Button(NeoAppStrings.text("Done")) { showsPermissions = false }
                }
            }
            .neoAlert(NeoAppStrings.text("Could Not Complete Action"), isPresented: Binding(
                get: { permissionError != nil },
                set: { if !$0 { permissionError = nil } }
            )) {
                Button(NeoAppStrings.text("OK"), role: .cancel) { permissionError = nil }
            } message: { Text(permissionError ?? "") }
        }
    }
}

/// The exit row measures its own active reserved region. No device dimensions
/// or permanent center gap are assumed; Apple's region includes its margins.
private nonisolated struct NeoAppDockGeometry: Equatable, Sendable {
    var width: CGFloat = 0
    var division: CGRect?

    private var verticalDivision: CGRect? {
        guard let division, division.height > division.width,
              division.maxX > 0, division.minX < width else { return nil }
        return division
    }

    var alignsTrailing: Bool {
        guard let division = verticalDivision else { return false }
        return width - min(width, division.maxX) > max(0, division.minX)
    }

    var availableWidth: CGFloat {
        guard let division = verticalDivision else { return .infinity }
        return max(0, alignsTrailing ? width - min(width, division.maxX) : min(width, division.minX))
    }
}
