import SwiftUI

struct CleanupResultsView: View {
    let model: CleanupViewModel

    @State private var cleaned: Set<String> = []

    private var results: [CleanupResult] { CleanupMockData.results }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Text("There are \(CleanupMockData.totalJunk) of junk files on your Mac.")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                CleanupPillButton(title: "Review All Junk") {
                    model.open(.cleanup)
                }
            }
            .padding(.top, 26)
            .padding(.horizontal, 24)

            if results.count >= 5 {
                HStack(alignment: .top, spacing: 12) {
                    resultCard(results[0], isTall: true)

                    VStack(spacing: 12) {
                        resultCard(results[1])
                        resultCard(results[3])
                    }

                    VStack(spacing: 12) {
                        resultCard(results[2])
                        resultCard(results[4])
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 22)
            }

            Spacer(minLength: 12)
        }
        .overlay(alignment: .topLeading) {
            CleanupBackButton {
                model.backToOverview()
            }
            .padding(.leading, 18)
            .padding(.top, 16)
        }
    }

    private func resultCard(_ result: CleanupResult, isTall: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Text("\(result.amount) of \(result.title) Found")
                    .font(.system(size: 16.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                GlossyIcon(
                    symbol: result.symbol,
                    colors: result.category.iconColors,
                    size: isTall ? 54 : 46,
                    rotation: 8
                )
            }

            if !result.description.isEmpty {
                Text(result.description)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.64))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 7)
                    .padding(.trailing, 12)
            }

            Spacer(minLength: 12)

            if isTall, !result.secondarySymbols.isEmpty {
                HStack(spacing: 2) {
                    ForEach(result.secondarySymbols, id: \.self) { symbol in
                        GlossyIcon(
                            symbol: symbol,
                            colors: result.category.iconColors,
                            size: 44,
                            rotation: Double(symbol.count % 7) - 3
                        )
                    }
                }
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                if cleaned.contains(result.id) {
                    Text("Cleaned")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .padding(.horizontal, 6)
                        .frame(height: 28)
                } else {
                    CleanupPillButton(title: "Review") {
                        model.open(result.category)
                    }

                    if result.canClean {
                        CleanupPillButton(title: "Clean", style: .solid) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                _ = cleaned.insert(result.id)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: isTall ? 402 : 195)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.13),
                            Color.white.opacity(0.055),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        }
    }
}
