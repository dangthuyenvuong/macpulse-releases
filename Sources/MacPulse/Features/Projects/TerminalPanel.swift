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
                ScrollView(.horizontal, showsIndicators: false) { chips(terminals) }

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

            if let session = terminals.active {
                TerminalHost(session: session)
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

    private func chips(_ terminals: ProjectTerminals) -> some View {
        HStack(spacing: 2) {
            ForEach(terminals.sessions) { session in
                TerminalChip(
                    session: session,
                    isSelected: session.id == terminals.activeID,
                    isFocused: model.focus == .terminal,
                    onSelect: { model.selectTerminal(session.id, in: project.id) },
                    onClose: {
                        if TerminalConfirmation.closeTerminal(session) {
                            model.closeTerminal(session.id, in: project.id)
                        }
                    }
                )
            }
        }
    }
}

private struct TerminalChip: View {
    let session: TerminalSession
    let isSelected: Bool
    let isFocused: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(spacing: 5) {
                    Image(systemName: "terminal")
                        .font(.system(size: 10))
                    Text(session.isExited ? "\(session.title) (đã thoát)" : session.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .padding(.leading, 8)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            IconButton(
                title: "Đóng terminal", icon: "xmark", iconSize: 8, weight: .bold, side: 18,
                action: onClose
            )
            .padding(.horizontal, 2)
            .opacity(isSelected || isHovered ? 1 : 0.35)
            .accessibilityLabel("Đóng \(session.title)")
        }
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Theme.cardBackgroundStrong : isHovered ? Theme.cardBackground : .clear)
        }
        // The same blue line as the focused editor tab.
        .overlay(alignment: .top) {
            Rectangle()
                .fill(isSelected && isFocused ? Theme.selection : .clear)
                .frame(height: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

private struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let terminal = session.view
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
