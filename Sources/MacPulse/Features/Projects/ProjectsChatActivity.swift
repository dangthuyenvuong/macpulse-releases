import AppKit
import MacPulseCore

/// How many chats are working, how many wait for an answer, and how many
/// finished and have not been looked at.
struct ChatCounts {
    var busy = 0
    var waiting = 0
    var unread = 0

    var summary: String {
        [waiting > 0 ? "\(waiting) chờ trả lời" : nil, busy > 0 ? "\(busy) đang chạy" : nil, unread > 0 ? "\(unread) chưa xem" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension ProjectsViewModel {
    /// Read for every project, so a tab can tell of a chat not on screen. A chat
    /// being looked at is noted as seen.
    func watchChatActivity() {
        if list.chatSeenSince == nil { markTrackingStart() }
        Task { [weak self] in
            while let self {
                for app in ChatApp.allCases {
                    let found = await catalog(app).activity()
                    if chatActivity[app] != found { chatActivity[app] = found }
                    adoptTaskChats(await catalog(app).taskChats(), app: app)
                    if isWatching(app), let focused = await catalog(app).focusedSession() {
                        markChatSeen(focused.id, app: app)
                    }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Whether the app's open chat is in front of the user.
    private func isWatching(_ app: ChatApp) -> Bool {
        // Nobody at the machine sees nothing.
        guard let any = CGEventType(rawValue: ~0),
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) < 120
        else { return false }
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app.bundleID { return true }
        // Docked, its window shows through this one.
        return NSApp.isActive && isOnScreen && isSidebarVisible && chatApp == app
            && docksChat && ClaudeDock.shared.isShowing(app)
    }

    func isUnread(_ sessionID: String, app: ChatApp) -> Bool {
        chatActivity[app]?.contains { $0.id == sessionID && list.isUnread($0, app: app) } == true
    }

    func isWaiting(_ sessionID: String, app: ChatApp) -> Bool {
        chatActivity[app]?.contains { $0.id == sessionID && $0.isWaiting } == true
    }

    func chatCounts(_ app: ChatApp, in project: DevProject) -> ChatCounts {
        guard let path = project.chatProject(for: app) else { return ChatCounts() }
        var counts = ChatCounts()
        for chat in chatActivity[app] ?? [] where chat.project == path {
            if chat.isBusy { counts.busy += 1 }
            if chat.isWaiting { counts.waiting += 1 }
            if list.isUnread(chat, app: app) { counts.unread += 1 }
        }
        return counts
    }

    func chatCounts(in project: DevProject) -> ChatCounts {
        ChatApp.allCases.reduce(into: ChatCounts()) { total, app in
            let counts = chatCounts(app, in: project)
            total.busy += counts.busy
            total.waiting += counts.waiting
            total.unread += counts.unread
        }
    }
}
