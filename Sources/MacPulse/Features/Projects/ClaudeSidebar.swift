import MacPulseCore
import SwiftUI

/// The Claude Code view of a project: the chats of the Claude project it is
/// matched with, each opening in the terminal.
struct ClaudeSidebar: View {
    let model: ProjectsViewModel
    let project: DevProject

    @State private var claudeProjects: [ClaudeProject] = []
    @State private var sessions: [ClaudeSession]?
    /// The project `sessions` belongs to.
    @State private var loaded: UUID?
    /// The last change of the open chat that was noted for a project.
    @State private var noted: Date?
    @State private var busy: Set<String> = []
    @State private var focused: (id: String, date: Date)?
    /// Shown as open at once, before the Claude app has recorded it.
    @State private var clicked: (id: String, date: Date)?
    @State private var search = ""
    @State private var showsArchived = false
    /// Raised to read the chats again.
    let reload: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            picker
                .padding(.horizontal, 10)
            if project.claudeProject == nil {
                suggestions
            } else {
                chats
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: "\(project.id) \(project.claudeProject ?? "") \(reload)") {
            sessions = project.claudeProject.flatMap { model.chatLists[$0] }
            loaded = sessions == nil ? nil : project.id
            while !Task.isCancelled {
                claudeProjects = await model.claude.projects()
                if let path = project.claudeProject {
                    let chats = await model.loadChats(of: path)
                    // Another project may have been picked while reading.
                    guard !Task.isCancelled else { return }
                    sessions = chats
                    loaded = project.id
                    noteOpenChat()
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
        // Cheap to read, and starting or finishing should show at once.
        .task {
            while !Task.isCancelled {
                busy = await model.claude.busySessionIDs()
                focused = await model.claude.focusedSession()
                noteOpenChat()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Claude projects that share a folder with this one come first.
    private var ranked: [(project: ClaudeProject, isMatch: Bool)] {
        let folders = Set(model.folders(of: project).map(\.path))
        let marked = claudeProjects.map { (project: $0, isMatch: folders.contains($0.path)) }
        return marked.filter(\.isMatch) + marked.filter { !$0.isMatch }
    }

    private var picker: some View {
        Menu {
            ForEach(ranked, id: \.project.id) { entry in
                Button("\(entry.isMatch ? "★ " : "")\(entry.project.name) (\(entry.project.sessionCount)) — \(entry.project.path)") {
                    model.setClaudeProject(entry.project.path, for: project.id)
                }
            }
            if project.claudeProject != nil {
                Divider()
                Button("Bỏ ghép") { model.setClaudeProject(nil, for: project.id) }
            }
        } label: {
            Text(project.claudeProject.map { URL(fileURLWithPath: $0).lastPathComponent }
                ?? "Chọn dự án Claude Code…")
                .font(.system(size: 12, weight: .semibold))
        }
        .help(project.claudeProject ?? "Ghép dự án này với một dự án trong Claude Code")
    }

    @ViewBuilder
    private var suggestions: some View {
        let matches = ranked.filter(\.isMatch)
        VStack(alignment: .leading, spacing: 8) {
            Text(matches.isEmpty
                ? "Chọn dự án Claude Code tương ứng để chỉ xem các chat của dự án đó."
                : "Dự án Claude Code trùng thư mục:")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
            ForEach(matches, id: \.project.id) { entry in
                DetailActionButton(title: "Ghép “\(entry.project.name)”", icon: "link") {
                    model.setClaudeProject(entry.project.path, for: project.id)
                }
            }
        }
        .padding(.horizontal, 10)
    }

    /// Remembers the open chat for the project it belongs to. Each change counts
    /// once, so two projects sharing chats do not take each other's.
    private func noteOpenChat() {
        guard let open = [focused, clicked].compactMap({ $0 }).max(by: { $0.date < $1.date }),
              open.date != noted, let loaded, loaded == model.selectedProject?.id,
              sessions?.contains(where: { $0.id == open.id }) == true
        else { return }
        noted = open.date
        model.setActiveChat(open.id, of: loaded)
    }

    private var shown: [ClaudeSession] {
        (sessions ?? []).filter {
            (showsArchived || !$0.isArchived)
                && (search.isEmpty || $0.title.localizedStandardContains(search))
        }
    }

    @ViewBuilder
    private var chats: some View {
        TextField("Tìm chat", text: $search)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .padding(.horizontal, 10)

        if sessions == nil {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { session in
                        ClaudeSessionRow(
                            session: session,
                            isActive: model.activeChat(of: project.id) == session.id,
                            isOpen: model.isClaudeSessionOpen(session.id, in: project.id),
                            isBusy: busy.contains(session.id),
                            exists: FileManager.default.fileExists(atPath: session.directory)
                        ) {
                            clicked = (session.id, Date())
                            noteOpenChat()
                            model.showInClaudeApp(session, in: project)
                        } onPin: {
                            model.toggleChatPin(session)
                            Task {
                                guard let path = project.claudeProject else { return }
                                let chats = await model.loadChats(of: path)
                                if path == self.project.claudeProject { sessions = chats }
                            }
                        }
                    }
                    if shown.isEmpty {
                        Text(search.isEmpty ? "Chưa có chat nào." : "Không tìm thấy chat.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(12)
                    }
                    if sessions?.contains(where: \.isArchived) == true {
                        Toggle("Hiện chat đã lưu trữ", isOn: $showsArchived)
                            .font(.system(size: 11))
                            .controlSize(.small)
                            .padding(10)
                    }
                }
            }
        }
    }
}

private struct ClaudeSessionRow: View {
    let session: ClaudeSession
    let isActive: Bool
    let isOpen: Bool
    let isBusy: Bool
    let exists: Bool
    let action: () -> Void
    let onPin: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Group {
                    if isBusy {
                        WorkingSpinner()
                    } else {
                        Image(systemName: session.isPinned ? "pin.fill" : "bubble.left")
                            .font(.system(size: 10))
                            .foregroundStyle(session.isPinned ? Theme.yellow : Theme.secondaryText)
                    }
                }
                .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title)
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(session.lastActivity.formatted(.relative(presentation: .named)))
                        .font(.system(size: 10))
                        .foregroundStyle(isActive ? Color.white.opacity(0.75) : Theme.tertiaryText)
                }
                Spacer(minLength: 0)
                if isOpen {
                    Circle()
                        .fill(Theme.green)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.leading, 10)
            // Room for the pin button.
            .padding(.trailing, isHovered ? 34 : 10)
            .padding(.vertical, 4)
            .background(isActive ? Theme.selection : isHovered ? Theme.cardBackgroundStrong : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!exists)
        .opacity(exists ? 1 : 0.45)
        .overlay(alignment: .trailing) {
            if isHovered {
                IconButton(
                    title: session.isPinned ? "Bỏ ghim" : "Ghim",
                    icon: session.isPinned ? "pin.slash" : "pin",
                    weight: .regular, side: 22, action: onPin
                )
                .padding(.trailing, 8)
            }
        }
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .help(exists ? session.title : "Thư mục của chat này không còn: \(session.directory)")
    }
}

/// The turning star Claude Code shows while it works.
private struct WorkingSpinner: View {
    // U+FE0E keeps the glyphs from turning into emoji.
    private static let frames = ["·", "✢", "✳\u{FE0E}", "✶", "✻", "✽", "✻", "✶", "✳\u{FE0E}", "✢"]
    private static let interval = 0.12

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.interval)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / Self.interval)
            Text(Self.frames[step % Self.frames.count])
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
        }
        .accessibilityLabel("AI đang làm việc")
    }
}
