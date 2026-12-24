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
                RunAllButtons(model: model, project: project)
                Spacer(minLength: 8)
                RunMenu(model: model, project: project)

                IconButton(title: "Terminal mới", icon: "plus") {
                    model.newTerminal(in: project)
                }
                IconButton(title: "Ẩn terminal (⌘J)", icon: "chevron.down") {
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

/// One button per `tasks.json`, starting all of its tasks.
struct RunAllButtons: View {
    let model: ProjectsViewModel
    let project: DevProject

    var body: some View {
        let folders = model.foldersWithTasks(in: project)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(folders, id: \.path) { folder in
                    DetailActionButton(
                        title: project.isWorkspace ? folder.name : "Chạy tất cả task",
                        icon: "play"
                    ) {
                        model.runAllTasks(of: folder, in: project)
                    }
                    .help("Chạy tất cả task trong \(folder.name)/.vscode/tasks.json")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TerminalPane: View {
    let session: TerminalSession
    let isActive: Bool
    let isSplit: Bool

    var body: some View {
        VStack(spacing: 0) {
            TerminalHost(session: session, isActive: isActive)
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
            Text(session.isExited ? "\(session.title) (đã thoát)" : session.title)
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if session.isAwaitingClose {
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
        .onHover { isHovered = $0 }
        .help(session.title)
        .contextMenu {
            if let onRestart { Button("Chạy lại", action: onRestart) }
            Button("Đóng terminal", action: onClose)
            if let onCloseGroup { Button("Đóng cả nhóm", action: onCloseGroup) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
    }
}

private struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession
    let isActive: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var wasActive = false
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let terminal = session.view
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
