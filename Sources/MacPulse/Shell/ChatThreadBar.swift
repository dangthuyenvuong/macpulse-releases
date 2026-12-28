import AppKit
import MacPulseCore
import SwiftUI

/// The chat last asked for from the popup, per app.
struct ChatPick: Equatable {
    /// Nil for a new chat, which has no id until something is sent.
    var id: String?
    var date: Date
}

/// Which chat the popup shows, and a button for a new one.
struct ChatThreadBar: View {
    let app: ChatApp
    @Binding var pick: ChatPick?
    /// The folder whose chats are listed.
    @Binding var folder: String?

    private var model: ProjectsViewModel { .shared }

    @State private var folders: [ChatProject] = []
    @State private var sessions: [ChatSession] = []
    @State private var focused: (id: String, date: Date)?
    @State private var isShowing = false
    @State private var isChoosingFolder = false
    @State private var search = ""

    /// A chat picked in the app itself after the last one picked here wins.
    private var currentID: String? {
        guard let pick else { return focused?.id }
        if let focused, focused.date > pick.date { return focused.id }
        return pick.id
    }

    private var title: String {
        if let currentID { return sessions.first { $0.id == currentID }?.title ?? "Chọn chat" }
        return pick == nil ? "Chọn chat" : "Chat mới"
    }

    private var folderName: String {
        guard let folder else { return "Chọn dự án" }
        return folders.first { $0.path == folder }?.name ?? URL(fileURLWithPath: folder).lastPathComponent
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                isChoosingFolder = false
                search = ""
                isShowing.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(folderName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.horizontal, 9)
                .frame(maxWidth: 420)
                .frame(height: 24)
                .background(Color.white.opacity(isShowing ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chọn luồng chat")
            // A popover is a window of its own, so the hole below does not cut it.
            .popover(isPresented: $isShowing, arrowEdge: .bottom) { list }

            Button(action: newChat) {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Chat mới")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .padding(.horizontal, 9)
                .frame(height: 24)
                .foregroundStyle(.white)
                .background(Theme.selection, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(folder == nil)
            .opacity(folder == nil ? 0.4 : 1)
        }
        .task {
            folders = await model.catalog(app).projects()
            if folder == nil { folder = defaultFolder }
            #if DEBUG
            if ProcessInfo.processInfo.environment["MACPULSE_CHAT_BUBBLE_THREADS"] != nil { isShowing = true }
            #endif
        }
        .task(id: folder) {
            sessions = folder.flatMap { model.cachedChats(app, of: $0) } ?? []
            while !Task.isCancelled {
                if let path = folder {
                    let chats = await model.loadChats(app, of: path)
                    guard !Task.isCancelled else { return }
                    sessions = chats
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .task {
            while !Task.isCancelled {
                focused = await model.catalog(app).focusedSession()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The open project's, else the one used last.
    private var defaultFolder: String? {
        if let project = model.selectedProject {
            if let path = project.chatProject(for: app) { return path }
            let paths = Set(model.folders(of: project).map(\.path))
            if let match = folders.first(where: { paths.contains($0.path) }) { return match.path }
        }
        return folders.first?.path
    }

    // MARK: - The list

    /// Chats still open come before the ones marked done.
    private var shown: [ChatSession] {
        let listed = sessions.filter {
            !$0.isArchived && (search.isEmpty || $0.title.localizedStandardContains(search))
        }
        return listed.filter { !model.isChatDone($0) } + listed.filter { model.isChatDone($0) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { isChoosingFolder.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                    Text(folderName).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: isChoosingFolder ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isChoosingFolder {
                TextField("Tìm chat", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }

            ScrollView {
                LazyVStack(spacing: 1) {
                    if isChoosingFolder {
                        ForEach(folders) { entry in
                            ChatThreadRow(title: entry.name, icon: "folder", isSelected: entry.path == folder) {
                                folder = entry.path
                                isChoosingFolder = false
                            }
                            .help(entry.path)
                        }
                    } else {
                        ForEach(shown) { chat in
                            ChatThreadRow(
                                title: chat.title,
                                icon: model.isChatDone(chat) ? "checkmark.circle" : chat.isPinned ? "pin.fill" : "bubble.left",
                                isSelected: chat.id == currentID
                            ) { show(chat) }
                            .disabled(!exists(chat.directory))
                        }
                        if shown.isEmpty {
                            Text(search.isEmpty ? "Chưa có chat nào." : "Không tìm thấy chat.")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.tertiaryText)
                                .padding(12)
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(width: 340, height: 360)
    }

    // MARK: - Actions

    private func show(_ chat: ChatSession) {
        isShowing = false
        guard let url = chat.desktopURL else { return }
        pick = ChatPick(id: chat.id, date: Date())
        model.markChatSeen(chat.id, app: app)
        // So that the project's own chat view comes back to this one.
        if let project = model.selectedProject, project.chatProject(for: app) == folder {
            model.setActiveChat(chat.id, app: app, of: project.id)
        }
        open(url)
    }

    private func newChat() {
        guard let folder, exists(folder), let url = app.newChatURL(folder: folder) else { return }
        pick = ChatPick(id: nil, date: Date())
        open(url)
    }

    private func open(_ url: URL) {
        if NSWorkspace.shared.open(url) { ClaudeDock.shared.placeWhenReady() }
    }

    private func exists(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

private struct ChatThreadRow: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                isSelected ? Theme.selection : isHovered ? Theme.cardBackgroundStrong : .clear,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
