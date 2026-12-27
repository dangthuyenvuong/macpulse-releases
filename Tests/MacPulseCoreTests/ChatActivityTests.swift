import Foundation
import Testing
@testable import MacPulseCore

@Suite("Unread chats")
struct ChatActivityTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }

    @Test("Unread is finished after it was last seen")
    func unread() {
        var list = DevProjectList()
        let chat = ChatActivity(id: "a", project: "/w", isBusy: false, finishedAt: ago(60), seenAt: ago(120))
        #expect(list.isUnread(chat, app: .claude, now: now))
        list.markChatSeen("a", upTo: ago(60), now: now)
        #expect(!list.isUnread(chat, app: .claude, now: now))

        let busy = ChatActivity(id: "b", project: "/w", isBusy: true, finishedAt: ago(60))
        #expect(!list.isUnread(busy, app: .claude, now: now))
        let old = ChatActivity(id: "c", project: "/w", isBusy: false, finishedAt: ago(8 * 86_400))
        #expect(!list.isUnread(old, app: .claude, now: now))

        // ChatGPT has no record of its own, so history does not count.
        list.chatSeenSince = ago(30)
        let earlier = ChatActivity(id: "d", project: "/w", isBusy: false, finishedAt: ago(60))
        #expect(!list.isUnread(earlier, app: .codex, now: now))
        #expect(list.isUnread(earlier, app: .claude, now: now))
    }

    @Test("Claude's records say which chats finished unseen")
    func claude() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-activity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = (0..<2).map { _ in UUID().uuidString.lowercased() }
        for folder in ["projects/-w", "desktop", "sessions"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(folder), withIntermediateDirectories: true
            )
        }
        try Data().write(to: root.appendingPathComponent("projects/-w/\(ids[0]).jsonl"))
        // The second record has no transcript, so it could not be opened.
        for (index, id) in ids.enumerated() {
            let record: [String: Any] = [
                "cliSessionId": id, "cwd": "/w/shop", "lastTurnEdgeAt": 5000, "lastFocusedAt": 4000,
            ]
            try JSONSerialization.data(withJSONObject: record)
                .write(to: root.appendingPathComponent("desktop/local_\(index).json"))
        }
        let catalog = ClaudeCatalog(
            transcripts: root.appendingPathComponent("projects"),
            desktop: root.appendingPathComponent("desktop"), live: root.appendingPathComponent("sessions")
        )
        let found = await catalog.activity()
        #expect(found == [ChatActivity(
            id: ids[0], project: "/w/shop", isBusy: false,
            finishedAt: Date(timeIntervalSince1970: 5), seenAt: Date(timeIntervalSince1970: 4)
        )])

        // Its process asking something is neither running nor unread.
        try JSONSerialization.data(withJSONObject: [
            "pid": Int(ProcessInfo.processInfo.processIdentifier), "sessionId": ids[0], "status": "waiting",
        ]).write(to: root.appendingPathComponent("sessions/1.json"))
        #expect(await catalog.activity() == [ChatActivity(
            id: ids[0], project: "/w/shop", isBusy: false, finishedAt: nil,
            seenAt: Date(timeIntervalSince1970: 4), isWaiting: true
        )])
    }
}
