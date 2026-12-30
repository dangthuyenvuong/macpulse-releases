import MacPulseCore
import SwiftUI

/// The Claude Code or ChatGPT view of a project: the chats of the folder it is
/// matched with, each opening in its app.
struct ChatSidebar: View {
    let model: ProjectsViewModel
    let project: DevProject
    let app: ChatApp

    private var chatProject: String? { project.chatProject(for: app) }

    @State private var chatProjects: [ChatProject] = []
    @State private var sessions: [ChatSession]?
    /// The project `sessions` belongs to.
    @State private var loaded: UUID?
    /// The last change of the open chat that was noted for a project.
    @State private var noted: Date?
    @State private var busy: Set<String> = []
    @State private var focused: (id: String, date: Date)?
    /// Shown as open at once, before the Claude app has recorded it.
    @State private var clicked: (id: String, date: Date)?
    /// Raised to read the chats again.
    let reload: Int

    private var filterKey: String { "\(project.id)/\(app.rawValue)" }
    private var filter: ChatFilter {
        get { model.chatFilters[filterKey] ?? ChatFilter() }
        nonmutating set { model.chatFilters[filterKey] = newValue }
    }
    private var search: String { filter.search }
    private var showsArchived: Bool { filter.showsArchived }
    private var showsDone: Bool { filter.showsDone }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            searchField
                .padding(.horizontal, 10)
            NewChatButton { model.newChat(app, in: project) }
                .disabled(chatProject == nil)
                .padding(.horizontal, 10)
            if chatProject == nil {
                suggestions
            } else {
                chats
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: "\(project.id) \(chatProject ?? "") \(reload)") {
            sessions = chatProject.flatMap { model.cachedChats(app, of: $0) }
            loaded = sessions == nil ? nil : project.id
            while !Task.isCancelled {
                chatProjects = await model.catalog(app).projects()
                if let path = chatProject {
                    let chats = await model.loadChats(app, of: path)
                    // Another project may have been picked while reading.
                    guard !Task.isCancelled else { return }
                    sessions = chats
                    loaded = project.id
                    noteOpenChat()
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .task(id: project.id) { model.loadTaskLinks() }
        // Cheap to read, and starting or finishing should show at once.
        .task {
            while !Task.isCancelled {
                busy = await model.catalog(app).busySessionIDs()
                focused = await model.catalog(app).focusedSession()
                noteOpenChat()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Claude projects that share a folder with this one come first.
    private var ranked: [(project: ChatProject, isMatch: Bool)] {
        let folders = Set(model.folders(of: project).map(\.path))
        let marked = chatProjects.map { (project: $0, isMatch: folders.contains($0.path)) }
        return marked.filter(\.isMatch) + marked.filter { !$0.isMatch }
    }

    private var picker: some View {
        Menu {
            ForEach(ranked, id: \.project.id) { entry in
                Button("\(entry.isMatch ? "★ " : "")\(entry.project.name) (\(entry.project.sessionCount)) — \(entry.project.path)") {
                    model.setChatProject(entry.project.path, app: app, for: project.id)
                }
            }
            if chatProject != nil {
                Divider()
                Button("Bỏ ghép") { model.setChatProject(nil, app: app, for: project.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(chatProject.map { URL(fileURLWithPath: $0).lastPathComponent }
                    ?? "Chọn dự án…")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(chatProject ?? "Ghép dự án này với một dự án trong \(app.title)")
    }

    /// The search box, with the Claude project its chats come from at its end.
    private var searchField: some View {
        HStack(spacing: 8) {
            TextField("Tìm chat", text: Binding(get: { filter.search }, set: { filter.search = $0 }))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .disabled(chatProject == nil)
            picker
                // A long name leaves room to type.
                .frame(maxWidth: 110, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.white.opacity(0.2))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var suggestions: some View {
        let matches = ranked.filter(\.isMatch)
        VStack(alignment: .leading, spacing: 8) {
            Text(matches.isEmpty
                ? "Chọn dự án \(app.title) tương ứng để chỉ xem các chat của dự án đó."
                : "Dự án \(app.title) trùng thư mục:")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
            ForEach(matches, id: \.project.id) { entry in
                DetailActionButton(title: "Ghép “\(entry.project.name)”", icon: "link") {
                    model.setChatProject(entry.project.path, app: app, for: project.id)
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
        model.setActiveChat(open.id, app: app, of: loaded)
    }

    private var listed: [ChatSession] {
        (sessions ?? []).filter { showsArchived || !$0.isArchived }
    }

    /// What is still being worked on; searching reaches done chats too.
    private var shown: [ChatSession] {
        listed.filter {
            search.isEmpty ? !isDone($0) : model.title(of: $0).localizedStandardContains(search)
        }
    }

    private var done: [ChatSession] {
        search.isEmpty ? listed.filter(isDone) : []
    }

    private func isDone(_ session: ChatSession) -> Bool {
        !busy.contains(session.id) && !model.isWaiting(session.id, app: app)
            && model.isChatDone(session)
    }

    @ViewBuilder
    private var chats: some View {
        if sessions == nil {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { row($0) }
                    if shown.isEmpty {
                        Text(!search.isEmpty ? "Không tìm thấy chat."
                            : done.isEmpty ? "Chưa có chat nào." : "Không còn chat nào đang dở.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(12)
                    }
                    if !done.isEmpty {
                        doneHeader
                        if showsDone {
                            ForEach(done) { row($0) }
                        }
                    }
                    if sessions?.contains(where: \.isArchived) == true {
                        Toggle("Hiện chat đã lưu trữ", isOn: Binding(
                            get: { filter.showsArchived }, set: { filter.showsArchived = $0 }
                        ))
                            .font(.system(size: 11))
                            .controlSize(.small)
                            .padding(10)
                    }
                }
                .background(ScrollMemory(key: "chats/\(filterKey)", model: model))
            }
        }
    }

    private var doneHeader: some View {
        Button { filter.showsDone.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: showsDone ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .frame(width: 14)
                Text("Đã xong (\(done.count))")
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A task's worktree has no board of its own.
    private var hasBoard: Bool { !TaskWorktree.isTaskWorktree(project.path) }

    private func row(_ session: ChatSession) -> some View {
        let linked = model.linkedTask(of: session)
        return ChatSessionRow(
            session: session,
            title: model.title(of: session),
            isActive: model.activeChat(app, of: project.id) == session.id,
            isOpen: model.isClaudeSessionOpen(session.id, in: project.id),
            isBusy: busy.contains(session.id),
            isWaiting: model.isWaiting(session.id, app: app),
            isUnread: !busy.contains(session.id) && model.isUnread(session.id, app: app),
            isDone: isDone(session),
            exists: FileManager.default.fileExists(atPath: session.directory),
            onTask: linked.map { found in { model.openTask(found.task, project: found.project) } },
            onCreateTask: linked == nil && hasBoard ? { model.createTask(from: session, in: project) } : nil
        ) {
            clicked = (session.id, Date())
            noteOpenChat()
            model.showInApp(session, in: project)
        } onRenameStart: {
            // The chat app may be on its way forward from the first click.
            ClaudeDock.shared.keepKeyboard(from: app)
        } onRename: { name in
            model.renameChat(session, to: name)
        } onDone: {
            model.toggleChatDone(session)
        } onPin: {
            model.toggleChatPin(session)
            Task {
                guard let path = chatProject else { return }
                let chats = await model.loadChats(app, of: path)
                if path == self.chatProject { sessions = chats }
            }
        }
    }
}

/// What a chat list is narrowed to, and which of its parts are open.
struct ChatFilter {
    var search = ""
    var showsArchived = false
    var showsDone = false
}

/// Tells whether the click being handled fell inside the view it is behind.
private struct ClickArea: NSViewRepresentable {
    @MainActor
    final class Handle {
        weak var view: NSView?

        var wasClicked: Bool {
            guard let view, let event = NSApp.currentEvent, event.window === view.window else { return false }
            return view.bounds.contains(view.convert(event.locationInWindow, from: nil))
        }
    }

    let handle: Handle

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { handle.view = view }
}

/// Starts a chat, as wide as the column so it is easy to find and hit.
private struct NewChatButton: View {
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                Text("Chat mới")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(
                Color.white.opacity(isHovered && isEnabled ? 0.18 : 0.1),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { isHovered = $0 }
    }
}

private struct ChatSessionRow: View {
    let session: ChatSession
    let title: String
    let isActive: Bool
    let isOpen: Bool
    let isBusy: Bool
    /// Asked something and waits for the answer.
    let isWaiting: Bool
    /// Finished since it was last looked at.
    let isUnread: Bool
    /// Marked as finished.
    let isDone: Bool
    let exists: Bool
    /// Set when the chat is linked to a task.
    let onTask: (() -> Void)?
    /// Set when the chat has no task yet and one can be made.
    let onCreateTask: (() -> Void)?
    let action: () -> Void
    let onRenameStart: () -> Void
    let onRename: (String) -> Void
    let onDone: () -> Void
    let onPin: () -> Void
    @State private var isHovered = false
    /// Where the name is, to tell a click on it from one on the rest of the row.
    @State private var titleArea = ClickArea.Handle()
    @State private var isRenaming = false
    /// A click on the name waits, in case a second one follows.
    @State private var opening: Task<Void, Never>?

    private func click() {
        let clicks = NSApp.currentEvent?.clickCount ?? 1
        opening?.cancel()
        guard titleArea.wasClicked else { return action() }
        if clicks > 1 { return startRenaming() }
        opening = Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { action() }
        }
    }

    private func startRenaming() {
        opening?.cancel()
        isRenaming = true
        onRenameStart()
    }

    private static func shortAge(of date: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(date) / 60))
        let days = minutes / 1440
        return switch minutes {
        case ..<1: "now"
        case ..<60: "\(minutes)m"
        case ..<1440: "\(minutes / 60)h"
        case ..<10080: "\(days)d"
        case ..<43200: "\(days / 7)w"
        case ..<525600: "\(days / 30)mo"
        default: "\(days / 365)y"
        }
    }

    var body: some View {
        if isRenaming { renameRow } else { row }
    }

    private var renameRow: some View {
        HStack(spacing: 7) {
            Color.clear.frame(width: 14, height: 16)
            InlineRenameField(name: title) { name in
                isRenaming = false
                if let name { onRename(name) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(isActive ? Theme.selection : Theme.cardBackgroundStrong)
    }

    private var row: some View {
        Button(action: click) {
            HStack(spacing: 7) {
                // Kept empty for other chats, so the titles stay in line.
                ZStack {
                    // A question matters more than work going on beside it.
                    if isWaiting {
                        Image(systemName: "questionmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.yellow)
                            .attentionPulse()
                    } else if isBusy {
                        WorkingSpinner(app: session.app)
                    } else if isDone {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.green)
                            .accessibilityLabel("Đã xong")
                    } else if session.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.yellow)
                    }
                }
                .frame(width: 14, height: 16)
                // The pin button stands here under the pointer.
                .opacity(isHovered ? 0 : 1)
                Text(title)
                    .font(.system(size: 12, weight: isUnread || isWaiting ? .bold : .regular))
                    .foregroundStyle(isDone && !isActive ? Theme.secondaryText : .white)
                    .lineLimit(1)
                    .background(ClickArea(handle: titleArea))
                Spacer(minLength: 0)
                if isWaiting {
                    Text("Chờ trả lời")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Theme.yellow, in: Capsule())
                        .fixedSize()
                }
                if isUnread {
                    Circle()
                        // Blue would be lost on the blue of the open chat.
                        .fill(isActive ? Color.white : Theme.selection)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel("Chưa xem")
                }
                if isOpen {
                    Circle()
                        .fill(Theme.green)
                        .frame(width: 6, height: 6)
                }
                // The buttons take its place under the pointer.
                if !isHovered {
                    Text(Self.shortAge(of: session.lastActivity))
                        .font(.system(size: 10))
                        .foregroundStyle(isActive ? Color.white.opacity(0.75) : Theme.tertiaryText)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .padding(.leading, 10)
            // Room for the buttons.
            .padding(.trailing, (isHovered ? 34 : 10) + (onTask == nil && onCreateTask == nil ? 0 : TaskLinkButton.room))
            .padding(.vertical, 6)
            .background(isActive ? Theme.selection : isHovered ? Theme.cardBackgroundStrong : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!exists)
        .opacity(exists ? 1 : 0.45)
        .overlay(alignment: .leading) {
            if isHovered {
                IconButton(
                    title: session.isPinned ? "Bỏ ghim" : "Ghim",
                    icon: session.isPinned ? "pin.slash" : "pin",
                    weight: .regular, side: 22, action: onPin
                )
                .padding(.leading, 6)
            }
        }
        .overlay(alignment: .trailing) {
            HStack(spacing: 2) {
                if isHovered {
                    IconButton(
                        title: isDone ? "Mở lại" : "Đánh dấu xong",
                        icon: isDone ? "arrow.uturn.backward" : "checkmark",
                        weight: .regular, side: 22, action: onDone
                    )
                }
                // Last, so hovering does not move it from under the pointer.
                if let onTask {
                    TaskLinkButton(isOnSelection: isActive, action: onTask)
                } else if let onCreateTask {
                    TaskLinkButton(isOnSelection: isActive, creates: true, action: onCreateTask)
                }
            }
            .padding(.trailing, 8)
        }
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .help(exists ? title : "Thư mục của chat này không còn: \(session.directory)")
    }
}

/// Opens the task of a linked chat, or makes one of a chat that has none, from
/// the same place. Filled for a task there is, outlined for one to be made.
struct TaskLinkButton: View {
    static let width: CGFloat = 50
    /// What a row leaves free for it.
    static let room = width + 4

    /// White on blue there, the other way round elsewhere.
    let isOnSelection: Bool
    var creates = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: creates ? "plus" : "checklist")
                    .font(.system(size: 9.5, weight: .bold))
                Text("Task")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(creates || !isOnSelection ? .white : Theme.selection)
            .frame(width: Self.width, height: 19)
            .background(fill, in: Capsule())
            .overlay {
                if creates { Capsule().strokeBorder(Color.white.opacity(isOnSelection ? 0.8 : 0.35)) }
            }
            .brightness(isHovered && !creates ? (isOnSelection ? -0.08 : 0.1) : 0)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .tooltip(title)
        .accessibilityLabel(title)
    }

    private var title: String { creates ? "Tạo task từ chat này" : "Mở task" }

    private var fill: Color {
        if creates { return Color.white.opacity(isHovered ? 0.22 : 0) }
        return isOnSelection ? .white : Theme.selection
    }
}

/// The turning star Claude Code shows while it works, white for ChatGPT.
private struct WorkingSpinner: View {
    // U+FE0E keeps the glyphs from turning into emoji.
    private static let frames = ["·", "✢", "✳\u{FE0E}", "✶", "✻", "✽", "✻", "✶", "✳\u{FE0E}", "✢"]
    private static let interval = 0.12

    let app: ChatApp

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.interval)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / Self.interval)
            Text(Self.frames[step % Self.frames.count])
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(app == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : .white)
        }
        .accessibilityLabel("AI đang làm việc")
    }
}
