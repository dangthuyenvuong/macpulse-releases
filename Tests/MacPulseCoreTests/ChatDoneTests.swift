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
}
