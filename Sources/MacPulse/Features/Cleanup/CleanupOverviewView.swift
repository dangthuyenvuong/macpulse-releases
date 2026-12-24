import SwiftUI

struct CleanupOverviewView: View {
    let model: CleanupViewModel

    private let topRow: [CleanupCategory] = [.cleanup, .protection, .performance]
    private let bottomRow: [CleanupCategory] = [.applications, .clutter]

    var body: some View {
        VStack(spacing: 0) {
            Text("Your tasks are ready to run. Look what we found:")
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 30)

            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    ForEach(topRow) { category in
                        OverviewCard(category: category) {
                            model.open(category)
                        }
                    }
                }

                HStack(spacing: 12) {
                    ForEach(bottomRow) { category in
                        OverviewCard(category: category) {
                            model.open(category)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)

            Spacer(minLength: 14)

            CircleActionButton(
                title: "Run",
                tint: Color(red: 0.86, green: 0.26, blue: 0.95),
                diameter: 92
            ) {
                model.startScan(for: nil)
            }
            .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct OverviewCard: View {
    let category: CleanupCategory
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                category.accent.opacity(0.30),
                                Color.black.opacity(0.32),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                GlossyIcon(
                    symbol: category.symbol,
                    colors: category.iconColors,
                    size: 148,
                    rotation: 8
                )
                .offset(x: 38, y: -32)

                VStack(alignment: .leading, spacing: 0) {
                    header

                    Spacer(minLength: 0)

                    Text(category.overviewResult)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.62)

                    HStack(alignment: .bottom, spacing: 8) {
                        Text(category.overviewStatus)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.66))

                        Spacer(minLength: 4)

                        if category == .cleanup {
                            reviewBadge
                        }
                    }
                    .padding(.top, 3)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(spacing: 7) {
            if category == .cleanup {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.22))
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 17, height: 17)
            }

            Text(category.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
    }

    private var reviewBadge: some View {
        Text("Review")
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.white.opacity(0.92))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background {
                Capsule().fill(Color.white.opacity(0.14))
            }
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            }
    }
}
