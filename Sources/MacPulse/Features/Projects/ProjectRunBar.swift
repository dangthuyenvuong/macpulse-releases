import MacPulseCore
import SwiftUI

private extension ProjectsViewModel {
    var canRunProject: Bool { isOnScreen && selectedProject != nil && quickOpen == nil }
}

struct RunProjectButton: View {
    let model: ProjectsViewModel

    var body: some View {
        Button("Run and Debug") { model.runAndDebug() }
            .keyboardShortcut(KeyEquivalent("\u{F708}"), modifiers: [])
            .disabled(!model.canRunProject)
    }
}

struct ProjectRunBar: View {
    let model: ProjectsViewModel
    private func running(in project: DevProject) -> TerminalSession? {
        let terminals = model.terminals(for: project.id)
        let launches = terminals.sessions.filter { session in
            guard let id = session.runItemID, !session.isExited, !session.isAwaitingClose else { return false }
            return id.hasPrefix("file:") || id.hasPrefix("launch:") ||
                id.hasPrefix("/") && id.contains("|launch:")
        }
        return launches.first { $0.id == terminals.activeID } ?? launches.last
    }

    var body: some View {
        if let project = model.selectedProject, let session = running(in: project) {
            HStack(spacing: 2) {
                Circle().fill(.green).frame(width: 6, height: 6).padding(.trailing, 4)
                Text(session.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 142, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .tooltip(session.title)
                Divider().frame(height: 14).padding(.horizontal, 4)
                if let ready = session.flutterReady {
                    IconButton(title: ready ? "Hot Reload" : "Hot Reload chưa sẵn sàng",
                               icon: "bolt.fill", tint: .yellow) {
                        model.flutterAction(.reload, session)
                    }
                    .disabled(!ready)
                    IconButton(title: session.restartReady ? "Hot Restart" : "Hot Restart chưa sẵn sàng",
                               icon: "arrow.clockwise", tint: .green) {
                        model.flutterAction(.restart, session)
                    }
                    .disabled(!session.restartReady)
                } else {
                    IconButton(title: "Hiện terminal", icon: "terminal") {
                        model.showTerminal(session.id, in: project.id)
                    }
                    IconButton(title: "Chạy lại", icon: "arrow.clockwise", tint: .green) {
                        model.restart(session, in: project)
                    }
                }
                IconButton(title: "Dừng", icon: "stop.fill", tint: .red) {
                    if TerminalConfirmation.closeTerminal(session) {
                        model.closeTerminal(session.id, in: project.id)
                    }
                }
            }
            .padding(.leading, 8).padding(.trailing, 2)
            .frame(height: 26)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        } else if model.selectedProject != nil {
            IconButton(title: "Run and Debug", icon: "play.fill", iconSize: 13, tint: .green, shortcut: "F5") {
                model.runAndDebug()
            }
            .disabled(!model.canRunProject)
        }
    }
}
