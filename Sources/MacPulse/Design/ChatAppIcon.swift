import AppKit
import MacPulseCore
import SwiftUI

/// The installed app's own icon, which tells Claude from ChatGPT at a glance.
struct ChatAppIcon: View {
    let app: ChatApp
    var size: CGFloat = 18

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
        if let image = AppIconCache.shared.icon(for: url?.path) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.8))
                .frame(width: size, height: size)
        }
    }
}
