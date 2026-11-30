import SwiftUI

/// Public, local styling policy for app-owned view trees. It does not change
/// any OS preference or the appearance of system-owned pickers/permissions.
struct NeoOpaqueEffects: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            base(content).scrollEdgeEffectHidden(true)
        } else {
            base(content)
        }
    }
    @ViewBuilder private func base(_ content: Content) -> some View {
        #if os(iOS)
        content.hoverEffectDisabled()
        #else
        content
        #endif
    }
}
