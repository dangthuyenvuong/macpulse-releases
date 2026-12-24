import MacPulseCore
import SwiftUI

struct ProviderTabBar: View {
    let providers: [SkillProviderGroup]
    let undetected: [SkillProviderGroup]
    let selection: String?
    let onSelect: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(providers) { provider in
                        tab(provider)
                    }
                }
                .padding(3)
            }
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.22))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.05), lineWidth: 1)
            }

            if !undetected.isEmpty {
                Menu {
                    ForEach(undetected) { provider in
                        Button(provider.name) {
                            onSelect(provider.id)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Khác")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 14)
    }

    private func tab(_ provider: SkillProviderGroup) -> some View {
        let isSelected = selection == provider.id

        return Button {
            onSelect(provider.id)
        } label: {
            HStack(spacing: 6) {
                ProviderMonogram(providerID: provider.id, name: provider.name, size: 15)

                Text(provider.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)

                Text("\(provider.skills.count)")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.cardBackgroundStrong)
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
