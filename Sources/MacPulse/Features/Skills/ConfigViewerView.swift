import AppKit
import MacPulseCore
import SwiftUI

struct ConfigViewerView: View {
    @Bindable var model: SkillsViewModel

    private var selectedItem: ConfigFileItem? {
        model.configFiles.first { $0.id == model.selectedConfigID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.configFiles.isEmpty {
                fileChips
            }

            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)

            content
        }
    }

    private var fileChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.configFiles) { item in
                    chip(item)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func chip(_ item: ConfigFileItem) -> some View {
        let isSelected = model.selectedConfigID == item.id

        return Button {
            model.selectConfigFile(item)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(item.exists ? Theme.green : Theme.tertiaryText)
                    .frame(width: 5, height: 5)

                Text(item.title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Theme.cardBackgroundStrong : Color.white.opacity(0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(isSelected ? 0.08 : 0.03), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .help(item.url.path)
    }

    @ViewBuilder
    private var content: some View {
        if let item = selectedItem {
            if !item.exists {
                emptyState(
                    icon: "gearshape",
                    title: "Chưa có file cấu hình",
                    message: "File này chưa tồn tại trên máy.",
                    path: item.url.path
                )
            } else if model.isLoadingConfig {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.configError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.yellow)
                    Text("Không đọc được file cấu hình")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(error)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                    Button("Thử lại") {
                        model.loadSelectedConfig()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.iconBlue)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let document = model.configDocument {
                documentView(item, document: document)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            emptyState(
                icon: "gearshape",
                title: "Chưa có file cấu hình",
                message: "Provider này chưa được khai báo file cấu hình.",
                path: model.selectedProvider?.rootPaths.first
            )
        }
    }

    private func documentView(_ item: ConfigFileItem, document: ConfigDocument) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(SkillPathFormatter.abbreviated(item.url.path))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.url.path)

                Spacer(minLength: 8)

                DetailActionButton(title: "Sao chép đường dẫn", icon: "doc.on.doc", isIconOnly: true) {
                    copy(item.url.path)
                }

                DetailActionButton(title: "Hiện trong Finder", icon: "folder", isIconOnly: true) {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }

                DetailActionButton(title: "Mở bằng ứng dụng khác", icon: "arrow.up.forward.square", isIconOnly: true) {
                    NSWorkspace.shared.open(item.url)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            if document.isTruncated {
                Text("Tệp lớn hơn 1 MB nên chỉ hiển thị phần đầu.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.yellow)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            ScrollView {
                Text(document.text.isEmpty ? "(Tệp trống)" : document.text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
            }
        }
    }

    private func emptyState(icon: String, title: String, message: String, path: String?) -> some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.cardBackgroundStrong)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.cardBorder, lineWidth: 1)
                    }

                Image(systemName: icon)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(width: 58, height: 58)

            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)

            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)

            if let path {
                Text(SkillPathFormatter.abbreviated(path))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 420)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
