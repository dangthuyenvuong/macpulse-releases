import AppKit
import MacPulseCore
import SwiftUI

struct TerminalPanel: View {
    let model: ProjectsViewModel
    let project: DevProject

    var body: some View {
        let terminals = model.terminals(for: project.id)

        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    TerminalChips(model: model, project: project)
                }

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

            if let session = terminals.active {
                TerminalHost(model: model, project: project, session: session)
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
            } else {
                Spacer(minLength: 0)
            }
        }
        .background(Color(red: 0.06, green: 0.06, blue: 0.07))
    }
}

/// The terminal tabs, in the panel and in the bar that stands in for it.
struct TerminalChips: View {
    let model: ProjectsViewModel
    let project: DevProject

    var body: some View {
        let terminals = model.terminals(for: project.id)

        HStack(spacing: terminals.isVisible ? 2 : 6) {
            ForEach(terminals.sessions) { session in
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
        // Keyboard input goes to the terminal being shown, once it has a window.
        DispatchQueue.main.async { terminal.window?.makeFirstResponder(terminal) }
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {}
}
