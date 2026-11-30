import SwiftUI

extension View {
    /// Export only a URL produced by the profile/app-scoped storage broker.
    @ViewBuilder func neoFileDrag(_ url: URL?) -> some View {
        if let url { draggable(url) } else { self }
    }
}
