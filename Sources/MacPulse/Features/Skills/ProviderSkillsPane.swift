import AppKit
import MacPulseCore
import SwiftUI

struct ProviderSkillsPane: View {
    @Bindable var model: SkillsViewModel
    let provider: SkillProviderGroup
    let onOpen: (Skill) -> Void
    let onCreate: () -> Void
    let onDelete: (Skill) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchField(placeholder: "Tìm skill", text: $model.searchText)

                IconButton(
                    title: "Tạo skill mới", icon: "plus", iconSize: 12,
                    tint: .white, side: 32, shortcut: "⌘N", action: onCreate
                )
                .keyboardShortcut("n", modifiers: .command)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if model.filteredSkills.isEmpty {
                        emptyState
                    } else {
                        ForEach(model.filteredSkills) { skill in
                            SkillRow(skill: skill) {
                                onOpen(skill)
                            }
                            .contextMenu {
                                Button("Mở SKILL.md") {
                                    NSWorkspace.shared.open(skill.skillFile)
                                }
                                Button("Hiện trong Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([skill.skillFile])
                                }
                                Button("Sao chép đường dẫn") {
                                    copy(skill.skillFile.path)
                                }
                                Divider()
                                Button("Xóa…", role: .destructive) {
                                    onDelete(skill)
                                }
                                .disabled(skill.isReadOnly)
                            }
                        }
                    }

                    if !model.unreadablePaths.isEmpty {
                        warnings
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(provider.skills.isEmpty ? "Provider này chưa có skill" : "Không có kết quả")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)

            if provider.skills.isEmpty {
                Text("Tạo skill mới, hoặc thêm vào thư mục global của provider.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if let root = provider.rootPaths.first {
                    Text(SkillPathFormatter.abbreviated(root))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                Text("Thử từ khóa khác hoặc kiểm tra chính tả.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 24)
    }

    private var warnings: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Không đọc được thư mục", systemImage: "exclamationmark.triangle")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.yellow)

            ForEach(model.unreadablePaths.prefix(4), id: \.self) { path in
                Text(SkillPathFormatter.abbreviated(path))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}

struct SkillRow: View {
    let skill: Skill
    let action: () -> Void

    @State private var isHovered = false

    private var accent: Color { ProviderStyle.color(for: skill.providerID) }

    private var badges: [SkillBadgeItem] {
        SkillBadges.items(for: skill)
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(accent.opacity(isHovered ? 0.28 : 0.16))

                    Image(systemName: skill.isReadOnly ? "lock.doc" : "doc.text")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 3) {
                    Text(skill.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if let summary = skill.summary {
                        Text(summary)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                    }

                    if !badges.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(badges) { badge in
                                SkillBadge(item: badge)
                            }
                        }
                    }
                }

                Spacer(minLength: 0)

                if isHovered {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.top, 6)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Color.white.opacity(0.05) : Color.clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
