import AppKit
import MacPulseCore
import SwiftUI

struct SkillDetailView: View {
    @Bindable var model: SkillsViewModel
    let skill: Skill
    let onBack: () -> Void
    let onDelete: (Skill) -> Void

    @State private var showPreviewWhileEditing = false

    var body: some View {
        content(skill)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.windowBackground)
            .onChange(of: skill.id) { _, _ in
                showPreviewWhileEditing = false
            }
    }

    private func content(_ skill: Skill) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(skill)
            toolbar(skill)
            Rectangle().fill(Theme.divider).frame(height: 1)
            notices(skill)
            editorOrReader(skill)
        }
    }

    private func header(_ skill: Skill) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9, weight: .bold))
                    Text("Danh sách skill")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                }
            }
            .buttonStyle(.plain)
            .padding(.bottom, 2)

            HStack(spacing: 6) {
                ProviderMonogram(providerID: skill.providerID, name: skill.providerName, size: 16)

                Text(skill.providerName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)

                Text("·")
                    .foregroundStyle(Theme.tertiaryText)

                Text(rootKindLabel(skill.rootKind))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.tertiaryText)

                Spacer(minLength: 6)

                ForEach(SkillBadges.items(for: skill)) { badge in
                    SkillBadge(item: badge)
                }
            }

            Text(skill.name)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)

            HStack(spacing: 7) {
                Text(SkillPathFormatter.abbreviated(skill.skillFile.path))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(skill.skillFile.path)

                IconButton(
                    title: "Sao chép đường dẫn", icon: "doc.on.doc", iconSize: 9.5,
                    tint: Theme.tertiaryText, side: 20
                ) { copy(skill.skillFile.path) }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 14)
    }

    private func toolbar(_ skill: Skill) -> some View {
        HStack(spacing: 8) {
            if model.isEditing {
                DetailActionButton(
                    title: "Lưu",
                    icon: "checkmark",
                    tint: Theme.green,
                    isEnabled: model.isDirty && !model.isSaving
                ) {
                    Task { await model.save() }
                }

                DetailActionButton(title: "Hủy", icon: "xmark", isEnabled: !model.isSaving) {
                    model.cancelEditing()
                }

                Spacer(minLength: 8)

                Picker("Chế độ", selection: $showPreviewWhileEditing) {
                    Text("Soạn").tag(false)
                    Text("Xem trước").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)
            } else {
                DetailActionButton(
                    title: "Sửa",
                    icon: "pencil",
                    tint: .white,
                    isEnabled: model.canEdit && model.document != nil
                ) {
                    model.beginEditing()
                }

                DetailActionButton(title: "Mở", icon: "arrow.up.forward.square", isIconOnly: true) {
                    NSWorkspace.shared.open(skill.skillFile)
                }

                DetailActionButton(title: "Finder", icon: "folder", isIconOnly: true) {
                    NSWorkspace.shared.activateFileViewerSelecting([skill.skillFile])
                }

                DetailActionButton(title: "Sao chép đường dẫn", icon: "doc.on.doc", isIconOnly: true) {
                    copy(skill.skillFile.path)
                }

                Spacer(minLength: 8)

                DetailActionButton(
                    title: "Xóa",
                    icon: "trash",
                    tint: Theme.red,
                    isEnabled: !skill.isReadOnly
                ) {
                    onDelete(skill)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private func notices(_ skill: Skill) -> some View {
        if skill.isReadOnly {
            notice("Skill tích hợp sẵn chỉ đọc.", icon: "lock", color: Theme.yellow)
        } else if skill.isSynced {
            notice("Skill được đồng bộ từ ứng dụng gốc; thay đổi có thể bị ghi đè.", icon: "arrow.triangle.2.circlepath", color: Theme.iconBlue)
        }

        if skill.isLinked {
            notice("Đây là liên kết; xóa sẽ chỉ gỡ liên kết, bản gốc vẫn còn.", icon: "link", color: Color(red: 0.72, green: 0.42, blue: 0.98))
        }

        if model.document?.isTruncated == true {
            notice("Tệp lớn hơn 1 MB nên chỉ hiển thị phần đầu.", icon: "scissors", color: Theme.yellow)
        }

        if let saveError = model.saveError {
            notice(saveError, icon: "exclamationmark.triangle", color: Theme.red)
        }
    }

    private func notice(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(color.opacity(0.10))
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func editorOrReader(_ skill: Skill) -> some View {
        if model.isLoadingDocument {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.documentError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.yellow)
                Text("Không đọc được SKILL.md")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                Button("Thử lại") {
                    model.reloadDocument()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.iconBlue)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.isEditing {
            if showPreviewWhileEditing {
                ScrollView {
                    MarkdownView(blocks: MarkdownBlockParser.parse(model.editorText))
                        .padding(24)
                        .frame(maxWidth: 820, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                TextEditor(text: $model.editorText)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .scrollContentBackground(.hidden)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.opacity(0.18))
            }
        } else if let document = model.document {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let summary = document.summary {
                        Text(summary)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        Rectangle()
                            .fill(Theme.divider)
                            .frame(height: 1)
                    }

                    MarkdownView(blocks: model.blocks)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func rootKindLabel(_ kind: SkillRootKind) -> String {
        switch kind {
        case .user: "Cá nhân"
        case .shared: "Dùng chung"
        case .synced: "Đồng bộ"
        case .builtIn: "Tích hợp sẵn"
        }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
