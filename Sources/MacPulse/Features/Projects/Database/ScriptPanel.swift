import AppKit
import MacPulseCore
import MacPulseDatabase
import SwiftUI

/// Takes the terminal's place while a table is open: a SQL editor and the
/// project's scripts, listed as the terminals are. Results go to the table above.
struct ScriptPanel: View {
    let model: ProjectsViewModel
    let project: DevProject
    let table: TableRef

    private var scripts: ScriptModel { model.scripts }

    var body: some View {
        let file = scripts.activeFile(of: project.id)
        let run = file.flatMap { scripts.runs[$0] }

        VStack(spacing: 0) {
            header(file, run)
            Rectangle().fill(Theme.divider).frame(height: 1)
            if let message = scripts.errorMessage {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.yellow)
                    .padding(6)
            }
            HStack(spacing: 0) {
                editor(file).frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(Theme.divider).frame(width: 1)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(scripts.files[project.id] ?? [], id: \.self) { url in
                            ScriptRow(model: model, project: project, url: url, isSelected: url == file)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(width: 210)
            }
        }
        .background(Color(red: 0.06, green: 0.06, blue: 0.07))
        .task(id: project.id) { scripts.prepare(project.id) }
    }

    private func header(_ file: URL?, _ run: ScriptModel.Run?) -> some View {
        HStack(spacing: 8) {
            if let file, run?.isRunning == true {
                DetailActionButton(title: "Dừng", icon: "stop.fill") { scripts.stop(file) }
            } else {
                DetailActionButton(title: "Chạy", icon: "play.fill", shortcut: "⌘↩") {
                    model.runScript(in: project, on: table)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(file == nil)
            }
            if let connection = model.databases.connection(table.connectionID) {
                Text("trên \(connection.displayName) › \(table.database)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            if run?.isRunning == true {
                ProgressView().controlSize(.mini)
            } else if let summary = run?.summary {
                Text(summary)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            IconButton(title: "Script mới", icon: "plus") { scripts.create(in: project.id) }
            IconButton(title: "Ẩn script", icon: "chevron.down", shortcut: "⌘J") {
                model.isScriptPanelVisible = false
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
    }

    @ViewBuilder
    private func editor(_ file: URL?) -> some View {
        if let file, let text = scripts.text(file, in: project.id) {
            CodeTextView(text: text, language: SyntaxLanguage.of(fileName: file.lastPathComponent)) {
                scripts.edit(file, in: project.id, text: $0)
            }
            .id(file)
        } else {
            note(file == nil ? "Chưa có script." : "File quá lớn hoặc không phải văn bản.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.tertiaryText)
            .multilineTextAlignment(.center)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A script in the column on the right, like a terminal's row.
private struct ScriptRow: View {
    let model: ProjectsViewModel
    let project: DevProject
    let url: URL
    let isSelected: Bool
    @State private var isHovered = false
    @State private var isRenaming = false
    @State private var name = ""
    @FocusState private var nameIsFocused: Bool

    private var title: String { url.deletingPathExtension().lastPathComponent }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "scroll")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 16)
            if isRenaming {
                TextField("", text: $name)
                    .textFieldStyle(.plain)
                    .focused($nameIsFocused)
                    .onSubmit(finishRenaming)
                    .onExitCommand { isRenaming = false }
                    .onChange(of: nameIsFocused) { was, focused in
                        if was, !focused, isRenaming { finishRenaming() }
                    }
            } else {
                Text(title).lineLimit(1)
            }
            Spacer(minLength: 0)
            if model.scripts.runs[url]?.isRunning == true {
                Circle().fill(Theme.green).frame(width: 6, height: 6)
            }
            if isHovered {
                IconButton(title: "Chuyển vào Thùng rác", icon: "trash", iconSize: 9, side: 18) {
                    model.scripts.trash(url, in: project.id)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(isSelected ? Color.white.opacity(0.12) : isHovered ? Theme.cardBackground : .clear)
        .contentShape(Rectangle())
        .onTapGesture { model.scripts.select(url, in: project.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { beginRenaming() })
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Đổi tên…", action: beginRenaming)
            Button("Script mới") { model.scripts.create(in: project.id) }
            Button("Hiện trong Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Chuyển vào Thùng rác") { model.scripts.trash(url, in: project.id) }
        }
    }

    private func beginRenaming() {
        name = title
        isRenaming = true
        DispatchQueue.main.async { nameIsFocused = true }
    }

    private func finishRenaming() {
        isRenaming = false
        model.scripts.rename(url, to: name, in: project.id)
    }
}
