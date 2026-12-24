import MacPulseCore
import SwiftUI

struct CreateSkillSheet: View {
    @Bindable var model: SkillsViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var rootID = ""
    @State private var name = ""
    @State private var summary = ""
    @State private var content = "# Skill mới\n\nMô tả khi nào nên dùng skill này.\n"
    @State private var showPreview = false

    private var choice: SkillsViewModel.ProviderChoice? {
        model.providerChoices.first { $0.id == rootID }
    }

    private var slugError: String? {
        name.isEmpty ? nil : SkillStore.slugError(name)
    }

    private var canCreate: Bool {
        !rootID.isEmpty
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && SkillStore.slugError(name) == nil
            && !model.isCreating
    }

    private var targetPath: String {
        guard let choice else { return "" }
        let slug = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return choice.root.url
            .appendingPathComponent(slug.isEmpty ? "<ten-skill>" : slug)
            .appendingPathComponent("SKILL.md")
            .path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            destinationField
            nameField
            summaryField
            contentField
            footer
        }
        .padding(24)
        .frame(width: 680, height: 640)
        .background(Theme.windowBackground)
        .tooltipHost()
        .onAppear {
            if rootID.isEmpty { rootID = model.defaultCreateRootID }
            model.clearCreateError()
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Tạo skill mới")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Skill sẽ được lưu vào thư mục global của provider đã chọn.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
            }

            Spacer()

            IconButton(title: "Đóng", icon: "xmark", iconSize: 10, weight: .bold, side: 26) {
                dismiss()
            }
        }
    }

    private var destinationField: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("NƠI LƯU")

            Picker("Nơi lưu", selection: $rootID) {
                ForEach(model.providerChoices) { option in
                    Text("\(option.providerName) · \(SkillPathFormatter.abbreviated(option.root.url.path))")
                        .tag(option.id)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(SkillPathFormatter.abbreviated(targetPath))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("TÊN SKILL")

            TextField(
                "",
                text: $name,
                prompt: Text("ví dụ: my-skill").foregroundStyle(Theme.tertiaryText)
            )
            .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(fieldBackground)

            if let slugError {
                Text(slugError)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.red)
            } else {
                Text("Chữ thường, số, dấu gạch ngang hoặc gạch dưới.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
    }

    private var summaryField: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("MÔ TẢ")

            TextField(
                "",
                text: $summary,
                prompt: Text("Khi nào AI nên dùng skill này?").foregroundStyle(Theme.tertiaryText)
            )
            .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(fieldBackground)
        }
    }

    private var contentField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                fieldLabel("NỘI DUNG")

                Spacer()

                Picker("Chế độ", selection: $showPreview) {
                    Text("Soạn").tag(false)
                    Text("Xem trước").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }

            if showPreview {
                ScrollView {
                    MarkdownView(blocks: MarkdownBlockParser.parse(content))
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(fieldBackground)
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $content)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .scrollContentBackground(.hidden)
                        .padding(10)

                    if content.isEmpty {
                        Text("Nội dung markdown của SKILL.md…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 18)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(fieldBackground)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let createError = model.createError {
                Text(createError)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.red)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Spacer()

                Button("Hủy") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    Task {
                        let created = await model.create(
                            rootID: rootID,
                            name: name,
                            description: summary,
                            body: content
                        )
                        if created { dismiss() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if model.isCreating {
                            ProgressView().controlSize(.mini)
                        }
                        Text("Tạo skill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.selection.opacity(canCreate ? 0.9 : 0.35))
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canCreate)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.7)
            .foregroundStyle(Theme.tertiaryText)
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.black.opacity(0.22))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.055), lineWidth: 1)
            }
    }
}
