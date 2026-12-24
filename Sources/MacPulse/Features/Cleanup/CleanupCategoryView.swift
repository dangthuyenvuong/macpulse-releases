import SwiftUI

struct CleanupCategoryView: View {
    let model: CleanupViewModel
    let category: CleanupCategory

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 26) {
                GlossyIcon(
                    symbol: category.symbol,
                    colors: category.iconColors,
                    size: 280,
                    rotation: -7
                )
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 0) {
                    Text(category.title)
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)

                    Text(category.tagline)
                        .font(.system(size: 14.5))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)

                    VStack(spacing: 11) {
                        ForEach(category.tasks) { task in
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [
                                                    category.accent,
                                                    category.accent.opacity(0.55),
                                                ],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                    Image(systemName: task.symbol)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .frame(width: 22, height: 22)

                                Text(task.title)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.white)

                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.top, 22)
                }
                .frame(maxWidth: 420, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 34)
            }
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 26)

            CircleActionButton(
                title: "Run",
                tint: category.accent,
                diameter: 98
            ) {
                model.startScan(for: category)
            }
            .padding(.bottom, 28)
        }
        .overlay(alignment: .topLeading) {
            CleanupBackButton {
                model.backToOverview()
            }
            .padding(.leading, 18)
            .padding(.top, 16)
        }
    }
}
