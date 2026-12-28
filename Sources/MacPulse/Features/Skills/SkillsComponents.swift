import MacPulseCore
import SwiftUI

enum SkillPathFormatter {
    static func abbreviated(
        _ path: String,
        home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        guard !home.isEmpty, path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }
}

enum ProviderStyle {
    static let palette: [Color] = [
        Theme.iconBlue,
        Color(red: 0.72, green: 0.42, blue: 0.98),
        Color(red: 0.30, green: 0.82, blue: 0.72),
        Color(red: 0.98, green: 0.60, blue: 0.30),
        Color(red: 0.96, green: 0.42, blue: 0.62),
        Theme.green,
        Color(red: 0.42, green: 0.62, blue: 1.0),
        Theme.yellow,
    ]

    static func color(for id: String) -> Color {
        var hash: UInt64 = 5381
        for scalar in id.unicodeScalars {
            hash = (hash &* 33) &+ UInt64(scalar.value)
        }
        return palette[Int(hash % UInt64(palette.count))]
    }

    static func monogram(for name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" })
        let letters = words.prefix(2).compactMap(\.first)
        let result = String(letters).uppercased()
        return result.isEmpty ? "AI" : result
    }
}

struct ProviderMonogram: View {
    let providerID: String
    let name: String
    var size: CGFloat = 20

    var body: some View {
        let color = ProviderStyle.color(for: providerID)

        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [color, color.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Text(ProviderStyle.monogram(for: name))
                .font(.system(size: max(7, size * 0.38), weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

struct SkillBadgeItem: Identifiable {
    let id: String
    let text: String
    let color: Color
}

enum SkillBadges {
    static func items(for skill: Skill, providerName: String? = nil) -> [SkillBadgeItem] {
        var items: [SkillBadgeItem] = []

        switch skill.rootKind {
        case .builtIn:
            items.append(.init(id: "built-in", text: "Tích hợp sẵn", color: Theme.yellow))
        case .synced:
            items.append(.init(id: "synced", text: "Đồng bộ", color: Theme.iconBlue))
        case .shared:
            items.append(.init(id: "shared", text: "Dùng chung", color: Theme.green))
        case .user:
            if let providerName {
                items.append(.init(id: "provider", text: providerName, color: Theme.secondaryText))
            }
        }

        if skill.isLinked {
            items.append(.init(
                id: "linked",
                text: "Liên kết",
                color: Color(red: 0.72, green: 0.42, blue: 0.98)
            ))
        }

        return items
    }
}

struct SkillBadge: View {
    let item: SkillBadgeItem

    var body: some View {
        Text(item.text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(item.color)
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background {
                Capsule().fill(item.color.opacity(0.14))
            }
            .lineLimit(1)
    }
}

struct DetailActionButton: View {
    let title: String
    let icon: String
    var tint: Color = Theme.secondaryText
    var isEnabled = true
    var isIconOnly = false
    /// Shown in the tooltip, not on the button.
    var shortcut: String?
    /// A spinner in place of the icon.
    var isBusy = false
    let action: () -> Void

    var body: some View {
        if isIconOnly {
            IconButton(title: title, icon: icon, tint: tint, side: 28, shortcut: shortcut, action: action)
                .disabled(!isEnabled)
        } else {
            labelled
        }
    }

    private var labelled: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 11, height: 11)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(isEnabled ? tint : Theme.tertiaryText)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(isEnabled ? 0.07 : 0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .tooltip(title, shortcut: shortcut)
    }
}
