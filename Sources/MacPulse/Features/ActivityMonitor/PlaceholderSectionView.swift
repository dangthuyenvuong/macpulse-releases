import SwiftUI

struct PlaceholderSectionView: View {
    let section: ActivitySection

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.cardBackgroundStrong)
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Theme.cardBorder, lineWidth: 1)
                    }

                Image(systemName: section.icon)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(width: 74, height: 74)

            VStack(spacing: 6) {
                Text("\(section.title) monitoring is next")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)

                Text("The Memory dashboard is ready. This tab is a placeholder for the next iteration.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PanelBackground())
    }
}
