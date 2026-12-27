import Foundation

/// Where one chat stands, for the running, waiting and unread marks.
public struct ChatActivity: Equatable, Sendable {
    public let id: String
    /// The project folder its chats are listed under.
    public let project: String
    public let isBusy: Bool
    /// It has asked something and goes no further until the user answers.
    public let isWaiting: Bool
    /// When its last turn ended; nil while working, waiting or when not known.
    public let finishedAt: Date?
    /// When the app itself last recorded the chat being brought up.
    public let seenAt: Date?

    public init(
        id: String, project: String, isBusy: Bool, finishedAt: Date?, seenAt: Date? = nil,
        isWaiting: Bool = false
    ) {
        self.id = id
        self.project = project
        self.isBusy = isBusy
        self.isWaiting = isWaiting
        self.finishedAt = finishedAt
        self.seenAt = seenAt
    }

    /// Older answers are not pointed out any more.
    public static let unreadLifetime: TimeInterval = 7 * 24 * 60 * 60

    /// Whether it finished after everything that shows it was seen. `seen` is
    /// what was noted here, `since` when noting began, for an app that keeps no
    /// record of its own.
    public func isUnread(seen: Date?, since: Date? = nil, now: Date = Date()) -> Bool {
        guard !isBusy, !isWaiting, let finishedAt, now.timeIntervalSince(finishedAt) < Self.unreadLifetime else { return false }
        return finishedAt > [seenAt, seen, since].compactMap { $0 }.max() ?? .distantPast
    }
}
