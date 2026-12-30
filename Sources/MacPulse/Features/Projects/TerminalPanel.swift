import AppKit
import MacPulseCore
import SwiftUI

struct TerminalPanel: View {
    let model: ProjectsViewModel
    let project: DevProject

    var body: some View {
        let terminals = model.terminals(for: project.id)
        let clusters = terminals.clusters
        // The group of the chosen terminal fills the panel, side by side.
        let shown = clusters.first { cluster in cluster.contains { $0.id == terminals.activeID } } ?? []

        VStack(spacing: 0) {
            HStack(spacing: 4) {
                RunButtons(model: model, project: project)
                Spacer(minLength: 8)
                RunMenu(model: model, project: project)

                IconButton(title: "Terminal mới", icon: "plus", shortcut: "⌃⇧`") {
                    model.newTerminal(in: project)
                }
                IconButton(title: "Ẩn terminal", icon: "chevron.down", shortcut: "⌘J") {
                    model.toggleTerminal(for: project)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)

            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)

            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, session in
                        if index > 0 {
                            Rectangle()
                                .fill(Theme.divider)
                                .frame(width: 1)
                        }
                        TerminalPane(
                            model: model,
                            project: project,
                            session: session,
                            isActive: session.id == terminals.activeID,
                            isSplit: shown.count > 1
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Rectangle()
                    .fill(Theme.divider)
                    .frame(width: 1)

                TerminalList(model: model, project: project, clusters: clusters, activeID: terminals.activeID)
                    .frame(width: 210)
            }
        }
        .background(Color(red: 0.06, green: 0.06, blue: 0.07))
    }
}

/// Per `tasks.json`: one button starting all of its tasks, and one for each
/// task that asks for its own.
struct RunButtons: View {
    let model: ProjectsViewModel
    let project: DevProject

    var body: some View {
        let folders = model.foldersWithTasks(in: project)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(folders, id: \.path) { folder in
                    DetailActionButton(
                        title: model.runConfigurations[folder.path]?.runAllLabel
                            ?? (project.isWorkspace ? folder.name : "Chạy tất cả task"),
                        icon: "play"
                    ) {
                        model.runAllTasks(of: folder, in: project)
                    }
                    .help("Chạy tất cả task trong \(folder.name)/.vscode/tasks.json")
                }
                ForEach(model.folders(of: project), id: \.path) { folder in
                    ForEach(model.runConfigurations[folder.path]?.buttons ?? [], id: \.task) { button in
                        toolbarButton(button, of: folder)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func toolbarButton(_ button: ToolbarButton, of folder: WorkspaceFolder) -> some View {
        let itemID = model.buttonItemID(button, in: folder)
        let isRunning = model.buttonRuns.isRunning(itemID, in: project.id)
        let outcome = model.buttonRuns.result(itemID, in: project.id)?.outcome
        let name = project.isWorkspace ? "\(button.title) · \(folder.name)" : button.title
        var title = name
        var icon = button.icon.map(TaskIcon.symbol) ?? "play"
        var tint = Theme.secondaryText
        if isRunning {
            title = "\(name) đang chạy…"
            tint = .white
        } else if outcome == .succeeded {
            (title, icon, tint) = ("\(name) xong", "checkmark", Theme.green)
        } else if outcome != nil {
            (title, icon, tint) = ("\(name) lỗi", "xmark", Theme.red)
        }
        return DetailActionButton(title: title, icon: icon, tint: tint, isBusy: isRunning) {
            model.press(button, of: folder, in: project)
        }
    }
}

private struct TerminalPane: View {
    let model: ProjectsViewModel
    let project: DevProject
    let session: TerminalSession
    let isActive: Bool
    let isSplit: Bool

    var body: some View {
        VStack(spacing: 0) {
            nameBar

            TerminalHost(model: model, project: project, session: session, isActive: isActive)
                .id(session.id)
                .padding(.leading, 10)
                .padding(.bottom, 4)

            if session.isAwaitingClose {
                Text("Không còn lệnh nào đang chạy — nhấn ⌃C để đóng terminal")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(isActive && isSplit ? Theme.selection : .clear)
                .frame(height: 2)
        }
    }

    /// Says which terminal this is without looking it up in the list.
    private var nameBar: some View {
        HStack(spacing: 6) {
            Image(systemName: TaskIcon.symbol(session.icon))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(TaskIcon.color(session.color))
            Text(session.isExited ? "\(session.title) (đã thoát)" : session.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isActive ? Color.white : Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .contentShape(Rectangle())
        .onTapGesture { session.view.window?.makeFirstResponder(session.view) }
        .help(session.title)
    }
}

/// The column of terminals on the right, with each group drawn as a tree.
private struct TerminalList: View {
    let model: ProjectsViewModel
    let project: DevProject
    let clusters: [[TerminalSession]]
    let activeID: UUID?

    var body: some View {
        ScrollView {
            // One flat list keyed by session, so a row is redrawn when its group
            // changes; rows nested per group kept their old branch and highlight.
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    row(entry.session, at: entry.index, in: entry.cluster)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private struct Entry: Identifiable {
        let session: TerminalSession
        let id: UUID
        let index: Int
        let cluster: [TerminalSession]
    }

    private var entries: [Entry] {
        clusters.flatMap { cluster in
            cluster.enumerated().map { index, session in
                Entry(session: session, id: session.id, index: index, cluster: cluster)
            }
        }
    }

    private func row(_ session: TerminalSession, at index: Int, in cluster: [TerminalSession]) -> TerminalRow {
        var branch: String?
        var closeGroup: (() -> Void)?
        if cluster.count > 1 {
            branch = index == 0 ? "┌" : index == cluster.count - 1 ? "└" : "├"
            closeGroup = { cluster.forEach(close) }
        }
        var restart: (() -> Void)?
        if session.runItemID != nil {
            restart = { model.restart(session, in: project) }
        }
        return TerminalRow(
            session: session,
            branch: branch,
            isSelected: session.id == activeID,
            isFocused: model.focus == .terminal,
            onSelect: { model.selectTerminal(session.id, in: project.id) },
            onNewTerminal: { model.newTerminal(in: project) },
            onCloseOthers: clusters.joined().count < 2 ? nil : {
                model.requestCloseTerminals(except: session.id, in: project.id)
            },
            onRestart: restart,
            onClose: { close(session) },
            onCloseGroup: closeGroup
        )
    }

    private func close(_ session: TerminalSession) {
        if TerminalConfirmation.closeTerminal(session) {
            model.closeTerminal(session.id, in: project.id)
        }
    }
}

private struct TerminalRow: View {
    let session: TerminalSession
    let branch: String?
    let isSelected: Bool
    let isFocused: Bool
    let onSelect: () -> Void
    let onNewTerminal: () -> Void
    let onCloseOthers: (() -> Void)?
    let onRestart: (() -> Void)?
    let onClose: () -> Void
    let onCloseGroup: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            if let branch {
                Text(branch)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Theme.tertiaryText)
            }
            Image(systemName: TaskIcon.symbol(session.icon))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(TaskIcon.color(session.color))
                .frame(width: 16)
            if session.isRenaming {
                TerminalNameField(session: session)
            } else {
                Text(session.isExited ? "\(session.title) (đã thoát)" : session.title)
                    .font(.system(size: 12))
                    .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if session.isRunning {
                Circle()
                    .fill(Theme.green)
                    .frame(width: 6, height: 6)
                    .help("Đang chạy lệnh")
            } else if session.isAwaitingClose {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.tertiaryText)
                    .help("Đã chạy xong")
            }
            if isHovered {
                if let onRestart {
                    IconButton(title: "Chạy lại", icon: "arrow.clockwise", iconSize: 9, side: 18, action: onRestart)
                }
                IconButton(title: "Đóng terminal", icon: "trash", iconSize: 9, side: 18, action: onClose)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(isSelected
            ? (isFocused ? Theme.selection.opacity(0.4) : Color.white.opacity(0.12))
            : isHovered ? Theme.cardBackground : .clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .simultaneousGesture(TapGesture(count: 2).onEnded { session.isRenaming = true })
        .onHover { isHovered = $0 }
        .help(session.title)
        .contextMenu {
            if let onRestart { Button("Chạy lại", action: onRestart) }
            Button("Đổi tên…") { session.isRenaming = true }
            Button("Terminal mới", action: onNewTerminal)
            Divider()
            Button("Đóng terminal", action: onClose)
            if let onCloseOthers { Button("Đóng các terminal khác", action: onCloseOthers) }
            if let onCloseGroup { Button("Đóng cả nhóm", action: onCloseGroup) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
    }
}

/// The terminal tabs of the bar that stands in for the hidden panel.
struct TerminalChips: View {
    let model: ProjectsViewModel
    let project: DevProject

    var body: some View {
        let terminals = model.terminals(for: project.id)

        HStack(spacing: terminals.isVisible ? 2 : 6) {
            ForEach(terminals.sessions.filter { $0.flutterReady == nil }) { session in
                TerminalChip(
                    session: session,
                    isSelected: terminals.isVisible && session.id == terminals.activeID,
                    isFocused: model.focus == .terminal,
                    isBoxed: !terminals.isVisible,
                    onSelect: { model.showTerminal(session.id, in: project.id) },
                    onClose: { close(session) }
                )
                .contextMenu {
                    Button("Đổi tên…") { session.isRenaming = true }
                    Button("Terminal mới") { model.newTerminal(in: project) }
                    Divider()
                    Button("Đóng terminal") { close(session) }
                    Button("Đóng các terminal khác") {
                        model.requestCloseTerminals(except: session.id, in: project.id)
                    }
                    .disabled(terminals.sessions.count < 2)
                }
            }
        }
    }

    private func close(_ session: TerminalSession) {
        if TerminalConfirmation.closeTerminal(session) {
            model.closeTerminal(session.id, in: project.id)
        }
    }
}

private struct TerminalChip: View {
    let session: TerminalSession
    let isSelected: Bool
    let isFocused: Bool
    /// Drawn like the Terminal button it sits beside while the panel is hidden.
    let isBoxed: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            if session.isRenaming {
                TerminalNameField(session: session)
            } else {
                Button(action: onSelect) {
                    HStack(spacing: 5) {
                        if session.isRunning {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 7, height: 7)
                                .frame(width: 12)
                        } else {
                            Image(systemName: "terminal")
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(width: 12)
                        }
                        Text(session.isExited ? "\(session.title) (đã thoát)" : session.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                    .padding(.leading, 8)
                    .frame(height: isBoxed ? 28 : 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityValue(session.isRunning ? "Đang chạy lệnh" : "")
                .simultaneousGesture(TapGesture(count: 2).onEnded { session.isRenaming = true })
            }

            IconButton(
                title: "Đóng terminal", icon: "xmark", iconSize: 8, weight: .bold, side: 18,
                // ⌘W closes only the terminal being used.
                shortcut: isSelected ? "⌘W" : nil,
                action: onClose
            )
            .padding(.horizontal, 2)
            .opacity(isSelected || isHovered ? 1 : 0.35)
            .accessibilityLabel("Đóng \(session.title)")
        }
        .background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(fill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(isBoxed ? 0.06 : 0), lineWidth: 1)
        }
        // The same blue line as the focused editor tab.
        .overlay(alignment: .top) {
            Rectangle()
                .fill(isSelected && isFocused ? Theme.selection : .clear)
                .frame(height: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onHover { isHovered = $0 }
    }

    private var cornerRadius: CGFloat { isBoxed ? 7 : 6 }

    private var fill: Color {
        if isBoxed { return Color.white.opacity(isHovered ? 0.11 : 0.07) }
        return isSelected ? Theme.cardBackgroundStrong : isHovered ? Theme.cardBackground : .clear
    }
}

/// The tab's name while it is being changed. Return or clicking away keeps it,
/// Escape drops it.
private struct TerminalNameField: View {
    let session: TerminalSession
    @State private var name = ""
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $name)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .frame(width: 120, height: 20)
            .padding(.horizontal, 4)
            .background(Theme.cardBackground)
            .overlay(Rectangle().stroke(Theme.selection, lineWidth: 1))
            .padding(.leading, 4)
            .focused($isFocused)
            .onAppear {
                name = session.title
                // After the menu that asked has given focus back.
                DispatchQueue.main.async { isFocused = true }
            }
            .onSubmit { finish(keeping: true) }
            .onExitCommand { finish(keeping: false) }
            .onChange(of: isFocused) { wasFocused, focused in
                if wasFocused, !focused { finish(keeping: true, returnsFocus: false) }
            }
            .accessibilityLabel("Tên terminal")
    }

    private func finish(keeping: Bool, returnsFocus: Bool = true) {
        guard !isDone else { return }
        isDone = true
        if keeping { session.rename(name) }
        session.isRenaming = false
        if returnsFocus { session.view.window?.makeFirstResponder(session.view) }
    }
}

private struct TerminalHost: NSViewRepresentable {
    let model: ProjectsViewModel
    let project: DevProject
    let session: TerminalSession
    let isActive: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var wasActive = false
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let terminal = session.view
        terminal.menuActions = TerminalMenuActions(
            rename: { [weak session] in session?.isRenaming = true },
            newTerminal: { [weak model] in model?.newTerminal(in: project) },
            clear: { [weak session] in session?.clear() },
            close: { [weak model, weak session] in
                guard let model, let session, TerminalConfirmation.closeTerminal(session) else { return }
                model.closeTerminal(session.id, in: project.id)
            }
        )
        terminal.removeFromSuperview()
        terminal.frame = container.bounds
        terminal.autoresizingMask = [.width, .height]
        container.addSubview(terminal)
        return container
    }

    /// Keyboard input goes to the chosen terminal, once it has a window.
    func updateNSView(_ container: NSView, context: Context) {
        defer { context.coordinator.wasActive = isActive }
        guard isActive, !context.coordinator.wasActive else { return }
        let terminal = session.view
        DispatchQueue.main.async { terminal.window?.makeFirstResponder(terminal) }
    }
}
