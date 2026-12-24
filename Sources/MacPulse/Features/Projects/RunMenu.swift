import MacPulseCore
import SwiftUI

/// The VS Code tasks and launch configurations that have no terminal yet.
struct RunMenu: View {
    let model: ProjectsViewModel
    let project: DevProject
    @State private var isShowing = false
    @State private var isHovered = false

    var body: some View {
        let problems = model.runProblems
        let items = model.availableRunItems(in: project)

        HStack(spacing: 4) {
            if let problem = problems.first {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(.yellow)
                    .help(problems.joined(separator: "\n"))
                    .accessibilityLabel(problem)
            }

            if !items.isEmpty {
                Button { isShowing.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9))
                        Text("Chạy")
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(
                        Color.white.opacity(isHovered || isShowing ? 0.14 : 0.09),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .fixedSize()
                // A popover, not a menu: with several displays, macOS opened
                // menus off screen in full screen, which looked like closing.
                .popover(isPresented: $isShowing, arrowEdge: .top) { list(items) }
            }
        }
    }

    private func list(_ items: [RunItem]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(items) { item in
                    RunRow(item: item, folderName: model.folders(of: project)
                        .first { $0.path == item.folder }?.name) {
                        isShowing = false
                        model.run(item, in: project)
                    }
                }
            }
            .padding(6)
        }
        .frame(width: 280)
        // A row is 26 points; longer lists scroll.
        .frame(height: min(CGFloat(items.count) * 27 + 11, 360))
    }
}

private struct RunRow: View {
    let item: RunItem
    let folderName: String?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: item.kind == .launch ? "play.fill" : "hammer")
                    .font(.system(size: 10))
                    .frame(width: 14)
                Text(item.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let folderName {
                    Text(folderName)
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                        .opacity(0.55)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                isHovered ? Theme.selection : .clear,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(item.name)
    }
}
