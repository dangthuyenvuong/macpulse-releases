import Foundation
import Testing
@testable import MacPulseCore

@Suite("Chat done marks")
struct ChatDoneTests {
    @Test("A done chat opens again once it goes on")
    func done() {
        var list = DevProjectList()
        let marked = Date(timeIntervalSince1970: 1_000)
        list.setChatDone(true, id: "a", now: marked)
        #expect(list.isChatDone("a", lastActivity: marked - 1))
        #expect(!list.isChatDone("a", lastActivity: marked + 1))
        list.setChatDone(false, id: "a")
        #expect(list.chatDone == nil)
    }

    @Test("A name given here wins, then one given in the app, then the task's")
    func names() {
        func chat(named: Bool) -> ChatSession {
            ChatSession(
                id: "a", title: "App", directory: "/", lastActivity: .distantPast,
                isPinned: false, isArchived: false, isNamedByUser: named
            )
        }
        var list = DevProjectList()
        #expect(list.title(of: chat(named: false)) == "App")
        list.setTaskChatName("Task\n  one", id: "a")
        list.setTaskChatName("Renamed task", id: "a")
        #expect(list.title(of: chat(named: false)) == "Task one")
        #expect(list.title(of: chat(named: true)) == "App")
        list.setChatName("Mine", id: "a")
        #expect(list.title(of: chat(named: true)) == "Mine")
        list.setChatName("  ", id: "a")
        #expect(list.chatNames == nil)
    }
}
