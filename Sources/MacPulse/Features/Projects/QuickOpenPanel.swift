import AppKit
import MacPulseCore
import Observation
import SwiftUI

/// What the ⌘P list is showing. It lives only while the list is open.
@MainActor
@Observable
final class QuickOpenModel {
    var query = "" {
        didSet { if query != oldValue { search() } }
    }
    private(set) var results: [QuickOpenMatch] = []
    private(set) var selected = 0
    private(set) var isLoading = true
    /// Shown before anything is typed, the latest first.
    private var recent: [QuickOpenFile]
    private var files: [QuickOpenFile] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    init(roots: [WorkspaceFolder], recent: [QuickOpenFile]) {
        self.recent = recent
        let roots = roots.map { (name: $0.name, path: $0.path) }
        show(recent.map { QuickOpenMatch(file: $0, score: 0, positions: []) })
        loadTask = Task { [weak self] in
            let listing = Task.detached(priority: .userInitiated) { QuickOpen.files(in: roots) }
            let files = await withTaskCancellationHandler { await listing.value } onCancel: { listing.cancel() }
            guard let self, !Task.isCancelled else { return }
            self.files = files
            isLoading = false
            search()
        }
    }

    func cancel() {
        loadTask?.cancel()
        searchTask?.cancel()
    }

    func move(by offset: Int) {
        guard !results.isEmpty else { return }
        // Wraps around, as in VS Code.
        selected = (selected + offset + results.count) % results.count
    }

    var selectedFile: QuickOpenFile? {
        results.indices.contains(selected) ? results[selected].file : nil
    }

    private func show(_ matches: [QuickOpenMatch]) {
        results = matches
        selected = 0
    }

    private func search() {
        searchTask?.cancel()
        let query = query
        guard !query.allSatisfy(\.isWhitespace) else {
            // Then the rest of the project, so the list is never blank.
            let known = Set(recent.map(\.path))
            let others = files.lazy.filter { !known.contains($0.path) }
            let shown = recent + others.prefix(max(0, QuickOpen.maxResults - recent.count))
            show(shown.map { QuickOpenMatch(file: $0, score: 0, positions: []) })
            return
        }
        let files = files
        searchTask = Task { [weak self] in
            let search = Task.detached(priority: .userInitiated) { QuickOpen.search(query, in: files) }
            let matches = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
            guard let self, !Task.isCancelled else { return }
            show(matches)
        }
    }
}

struct QuickOpenPanel: View {
    let model: ProjectsViewModel
    let quickOpen: QuickOpenModel

    var body: some View {
        ZStack(alignment: .top) {
            // A click anywhere else closes the list.
            Color.black.opacity(0.001)
                .onTapGesture { model.closeQuickOpen() }

            VStack(spacing: 0) {
                QuickOpenField(text: Binding(
                    get: { quickOpen.query },
                    set: { quickOpen.query = $0 }
                ))
                .frame(height: 20)
                .padding(10)

                Rectangle()
                    .fill(Theme.divider)
                    .frame(height: 1)

                list
            }
            .frame(maxWidth: 560)
            .background(Theme.sidebarBackground, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.14)))
            .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
            .padding(.horizontal, 24)
            .padding(.top, 34)
        }
    }

    @ViewBuilder
    private var list: some View {
        if quickOpen.results.isEmpty {
            Text(quickOpen.isLoading ? "Đang đọc danh sách file…" : "Không tìm thấy file")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(quickOpen.results.enumerated()), id: \.element.file.id) { index, match in
                            row(match, isSelected: index == quickOpen.selected)
                                .id(match.file.id)
                                .onTapGesture { model.openFromQuickOpen(match.file) }
                        }
                    }
                    .padding(4)
                }
                .frame(height: min(CGFloat(quickOpen.results.count) * 26 + 8, 320))
                .onChange(of: quickOpen.selected) {
                    if let file = quickOpen.selectedFile { proxy.scrollTo(file.id) }
                }
            }
        }
    }

    private func row(_ match: QuickOpenMatch, isSelected: Bool) -> some View {
        let path = Array(match.file.relativePath)
        let nameStart = path.count - match.file.name.count
        let matched = Set(match.positions)
        return HStack(spacing: 6) {
            FileIcon(name: match.file.name)
            Text(highlighted(path, nameStart..<path.count, matched))
                .font(.system(size: 12.5))
                .lineLimit(1)
                .layoutPriority(1)
            Text(highlighted(path, 0..<max(0, nameStart - 1), matched))
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? Color.white.opacity(0.75) : Theme.tertiaryText)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(isSelected ? Theme.selection.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }

    private func highlighted(_ path: [Character], _ range: Range<Int>, _ matched: Set<Int>) -> AttributedString {
        var result = AttributedString()
        for index in range {
            var character = AttributedString(String(path[index]))
            if matched.contains(index) {
                character.foregroundColor = Theme.yellow
                character.inlinePresentationIntent = .stronglyEmphasized
            }
            result += character
        }
        return result
    }
}

/// A text field that takes the keyboard as soon as it appears.
private struct QuickOpenField: NSViewRepresentable {
    @Binding var text: String

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                window?.makeFirstResponder(self)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.stringValue = text
        field.placeholderString = "Tìm file theo tên"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13.5)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }
}
