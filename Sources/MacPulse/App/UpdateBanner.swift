import SwiftUI

/// Shown over the window when an update arrives while the app is in use.
struct UpdateBanner: View {
    private let updater = AppUpdater.shared

    var body: some View {
        if let version = updater.readyVersion, !updater.isBannerDismissed {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.green)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Đã có MacPulse \(version)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Cập nhật sẽ mở lại phần mềm.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }

                Button("Bỏ qua") { updater.skipBanner() }
                Button("Cập nhật") { updater.restartToUpdate() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.selection)
            }
            .padding(14)
            .background(Theme.sidebarBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.cardBorder))
            .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
            .padding(16)
        }
    }
}
