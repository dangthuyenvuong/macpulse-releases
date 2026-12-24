import AppKit
import SwiftUI

@MainActor
final class AppIconCache {
    static let shared = AppIconCache()

    private let cache = NSCache<NSString, NSImage>()

    func icon(for path: String?) -> NSImage? {
        guard let path, !path.isEmpty else { return nil }

        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 64, height: 64)
        cache.setObject(icon, forKey: key)
        return icon
    }
}

struct ProcessIcon: View {
    let appBundlePath: String?
    let executablePath: String?
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let image = AppIconCache.shared.icon(
                for: appBundlePath ?? executablePath
            ) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: size * 0.55))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(width: size, height: size)
    }
}
