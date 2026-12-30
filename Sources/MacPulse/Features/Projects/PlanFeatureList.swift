import MacPulseCore
import SwiftUI

/// The features of the plan, by how far they are. Only the AI that did the work
/// says one is done: nothing here puts a feature in "Đã có", though one can be
/// sent back or deleted. So there is no Markdown editor beside the list either.
struct PlanFeatureList: View {
    let model: ProjectsViewModel

    @State private var newFeature = ""
    /// The section a new item is being typed in.
    @State private var adding: String?
    @State private var draft = ""
    @State private var editing: PlanFeature?
    @State private var editedText = ""
    @State private var deleting: PlanFeature?
    @State private var showsDone = false
    @State private var target: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case new, add, edit }

    private var sections: [PlanFeatureSection] { model.planSections }
    private var all: [PlanFeature] { sections.flatMap(\.features) }
    private var done: Int {
        sections.reduce(0) { sum, section in
            sum + (section.kind == .done ? section.features.count : section.features.filter(\.isTicked).count)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                newField
                ForEach(sections) { sectionView($0) }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: focus) { old, new in
            // Clicking away keeps what was typed.
            if old == .edit, new != .edit { commitEdit() }
            if old == .add, new != .add { commitAdd(); adding = nil }
        }
        .alert("Xóa tính năng này?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { feature in
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) { model.changeFeatures { try $0.removeFeature(feature) } }
        } message: { Text($0.text) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tính năng").font(.system(size: 24, weight: .bold))
            HStack(spacing: 10) {
                ProgressView(value: all.isEmpty ? 0 : Double(done) / Double(all.count))
                    .tint(Theme.green)
                    .frame(maxWidth: 220)
                Text("\(done)/\(all.count) đã có")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var newField: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Theme.iconBlue)
            TextField("Thêm tính năng muốn làm, rồi nhấn Enter", text: $newFeature)
                .textFieldStyle(.plain)
                .focused($focus, equals: .new)
                .onSubmit {
                    if model.changeFeatures({ try $0.addFeature(newFeature, to: "Muốn thêm") }) { newFeature = "" }
                    focus = .new
                }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.cardBackgroundStrong, in: RoundedRectangle(cornerRadius: 10))
    }

    private func style(_ kind: PlanFeatureSection.Kind) -> (icon: String, tint: Color) {
        switch kind {
        case .doing: ("circle.lefthalf.filled", Theme.yellow)
        case .wanted: ("circle", Theme.iconBlue)
        case .done: ("checkmark.circle.fill", Theme.green)
        case .other: ("circle.dashed", Theme.secondaryText)
        }
    }

    private func sectionView(_ section: PlanFeatureSection) -> some View {
        let style = style(section.kind)
        let open = section.kind != .done || showsDone
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(style.tint).frame(width: 8, height: 8)
                Text(section.title).font(.system(size: 13, weight: .semibold))
                Text("\(section.features.count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(Theme.cardBackground, in: Capsule())
                if section.kind == .done {
                    IconButton(title: showsDone ? "Thu gọn" : "Mở ra", icon: showsDone ? "chevron.down" : "chevron.right") {
                        showsDone.toggle()
                    }
                }
                if section.kind == .done {
                    Text("AI tự cập nhật khi làm xong task")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryText)
                }
                Spacer()
                if section.kind != .done {
                    IconButton(title: "Thêm vào “\(section.title)”", icon: "plus") {
                        commitAdd()
                        draft = ""
                        adding = section.title
                        DispatchQueue.main.async { focus = .add }
                    }
                }
            }
            if open {
                ForEach(section.features) { row($0, in: section) }
                if adding == section.title {
                    field($draft, .add) {
                        commitAdd()
                        // Ready for the next one.
                        focus = .add
                    } cancel: {
                        draft = ""
                        adding = nil
                    }
                } else if section.features.isEmpty {
                    Text(section.kind == .done
                         ? "Chưa có gì. AI sẽ chuyển vào đây khi làm xong."
                         : "Chưa có gì. Kéo một tính năng vào đây hoặc bấm +.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Theme.divider, style: StrokeStyle(lineWidth: 1, dash: [4])))
                }
            }
        }
        .padding(6)
        .background(target == section.id ? style.tint.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, _ in
            guard section.kind != .done, let feature = all.first(where: { $0.id == ids.first }) else { return false }
            return model.changeFeatures { try $0.moveFeature(feature, to: section.title) }
        } isTargeted: { over in
            if over { target = section.id } else if target == section.id { target = nil }
        }
    }

    @ViewBuilder private func row(_ feature: PlanFeature, in section: PlanFeatureSection) -> some View {
        if editing?.id == feature.id, section.kind != .done {
            field($editedText, .edit) { commitEdit() } cancel: { editing = nil }
        } else {
            let isDone = section.kind == .done || feature.isTicked
            let style = style(isDone ? .done : section.kind)
            PlanFeatureRow(
                feature: feature, isDone: isDone, icon: style.icon, tint: style.tint,
                start: section.kind == .wanted ? { move(feature, .doing) } : nil,
                reopen: section.kind == .done ? { move(feature, .wanted) } : nil,
                // Rewording a finished one would claim something else was done.
                edit: section.kind == .done ? nil : { beginEdit(feature) },
                delete: { deleting = feature }
            )
            .draggable(feature.id)
            .contextMenu {
                if section.kind != .done { Button("Sửa") { beginEdit(feature) } }
                Menu("Chuyển sang") {
                    ForEach(sections.filter { $0.id != section.id && $0.kind != .done }) { other in
                        Button(other.title) { model.changeFeatures { try $0.moveFeature(feature, to: other.title) } }
                    }
                }
                Divider()
                Button("Xóa…", role: .destructive) { deleting = feature }
            }
        }
    }

    private func field(
        _ text: Binding<String>, _ kind: Field, submit: @escaping () -> Void, cancel: @escaping () -> Void
    ) -> some View {
        TextField("Tên tính năng", text: text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($focus, equals: kind)
            .onSubmit(submit)
            .onExitCommand(perform: cancel)
            .padding(10)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.selection))
    }

    private func move(_ feature: PlanFeature, _ kind: PlanFeatureSection.Kind) {
        guard let to = sections.first(where: { $0.kind == kind }) else { return }
        model.changeFeatures { try $0.moveFeature(feature, to: to.title) }
    }

    private func beginEdit(_ feature: PlanFeature) {
        commitEdit()
        editedText = feature.text
        editing = feature
        DispatchQueue.main.async { focus = .edit }
    }

    private func commitEdit() {
        guard let feature = editing else { return }
        editing = nil
        model.renameFeature(feature, to: editedText)
    }

    private func commitAdd() {
        guard let section = adding else { return }
        if model.changeFeatures({ try $0.addFeature(draft, to: section) }) { draft = "" }
    }
}

private struct PlanFeatureRow: View {
    let feature: PlanFeature
    let isDone: Bool
    let icon: String
    let tint: Color
    /// Only for a feature not started.
    let start: (() -> Void)?
    /// Only for a finished one that turns out not to be.
    let reopen: (() -> Void)?
    let edit: (() -> Void)?
    let delete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .accessibilityLabel(isDone ? "Đã có" : "Chưa xong")
            VStack(alignment: .leading, spacing: 3) {
                Text(feature.text)
                    .font(.system(size: 13))
                    .foregroundStyle(isDone ? Theme.secondaryText : .primary)
                if !feature.details.isEmpty {
                    Text(feature.details.joined(separator: "\n"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(4)
                }
            }
            .padding(.top, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Kept in the layout, so the text does not reflow under the pointer.
            HStack(spacing: 2) {
                if let start {
                    IconButton(title: "Bắt đầu làm", icon: "play.fill", side: 22, action: start)
                }
                if let reopen {
                    IconButton(title: "Chưa đạt, đưa lại vào “Muốn thêm”", icon: "arrow.uturn.backward",
                               side: 22, action: reopen)
                }
                if let edit {
                    IconButton(title: "Sửa", icon: "pencil", side: 22, action: edit)
                }
                IconButton(title: "Xóa", icon: "trash", side: 22, action: delete)
            }
            .opacity(isHovered ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(isHovered ? Theme.cardBackgroundStrong : Theme.cardBackground,
                    in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { edit?() }
    }
}
