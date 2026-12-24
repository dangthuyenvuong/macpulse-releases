import MacPulseCore
import SwiftUI

struct ProviderSubSidebar: View {
    let provider: SkillProviderGroup
    let selection: ProviderSubSection
    let skillCount: Int
    let configCount: Int
    let projectCount: Int?
    let onSelect: (ProviderSubSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header

            ForEach(ProviderSubSection.allCases) { section in
                row(section)
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 190)
        .background(Color.black.opacity(0.14))
    }

    private var header: some View {
        HStack(spacing: 8) {
            ProviderMonogram(providerID: provider.id, name: provider.name, size: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(provider.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(provider.isDetected ? "Đã cài đặt" : "Chưa phát hiện")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 12)
    }

    private func row(_ section: ProviderSubSection) -> some View {
        let isSelected = selection == section

        return Button {
            onSelect(section)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 18)

                Text(section.title)
                    .font(.system(size: 12.5, weight: .medium))

                Spacer(minLength: 4)

                if let count = count(for: section) {
                    Text("\(count)")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background {
                            Capsule().fill(Color.white.opacity(0.06))
                        }
                }
            }
            .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
            .padding(.horizontal, 9)
            .frame(height: 34)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Theme.cardBackgroundStrong : Color.clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func count(for section: ProviderSubSection) -> Int? {
        switch section {
        case .skills: skillCount
        case .config: configCount
        case .projects: projectCount
        }
    }
}
