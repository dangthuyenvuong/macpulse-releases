import Foundation
import Testing
@testable import MacPulseCore

@Test func backgroundArgumentsPassOnlyKnownValues() {
    let good = BackgroundOptions(model: "opus", effort: "high", permission: "plan")
    #expect(good.arguments(name: "n", prompt: "p")
        == ["--bg", "--remote-control", "--name", "n", "--model", "opus", "--effort", "high", "--permission-mode", "plan", "p"])
    let odd = BackgroundOptions(model: "--settings", effort: "x", permission: "--dangerously-skip-permissions")
    #expect(odd.arguments(name: "n", prompt: "p") == ["--bg", "--remote-control", "--name", "n", "--permission-mode", "auto", "p"])
}

@Test func readsWhatClaudePrints() {
    #expect(ClaudeCLI.version(in: "2.1.358 (Claude Code)") == [2, 1, 358])
    #expect(ClaudeCLI.isLoggedIn("noise\n{ \"loggedIn\": false }") == false)
    #expect(ClaudeCLI.isLoggedIn("Unknown command") == nil)
    let started = "Starting background service…\nbackgrounded · deebe406 · a name\n  claude attach deebe406"
    #expect(ClaudeCLI.backgroundID(started) == "deebe406")
    let list = "[profile]\n[\n {\"id\": \"deebe406\", \"sessionId\": \"abc\"}\n]\n"
    #expect(ClaudeCLI.sessionID(ofJob: "deebe406", in: list) == "abc")
    #expect(ClaudeCLI.sessionID(ofJob: "other", in: list) == nil)
}

@Test func opensOnlyAnthropicSignInPages() {
    let url = ClaudeCLI.signInURL(in: "visit:\nhttps://claude.ai/oauth/authorize?a=1\nPaste code")
    #expect(url?.host() == "claude.ai")
    #expect(ClaudeCLI.signInURL(in: "https://claude.ai.example.com/x http://claude.ai/y") == nil)
}

@Test func runsWithoutTheVariablesOfAnOuterSession() {
    let result = ClaudeCLI.environment([
        "CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "x", "ANTHROPIC_BASE_URL": "u",
        "CLAUDE_CONFIG_DIR": "/c", "HOME": "/h"
    ])
    #expect(Set(result.keys) == ["CLAUDE_CONFIG_DIR", "HOME", "PATH"])
    #expect(ClaudeCLI.environment(["ANTHROPIC_API_KEY": "k"])["ANTHROPIC_API_KEY"] == "k")
}

@Test func findsBackgroundJobsAmongLiveSessions() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let record: [String: Any] = [
        "pid": Int(getpid()), "sessionId": "s", "kind": "bg", "jobId": "deebe406", "status": "waiting"
    ]
    try JSONSerialization.data(withJSONObject: record).write(to: folder.appendingPathComponent("1.json"))
    let catalog = ClaudeCatalog(transcripts: folder, desktop: folder, live: folder)
    let job = await catalog.backgroundJob(of: "s")
    #expect(job == ClaudeCatalog.BackgroundJob(id: "deebe406", isBusy: false, isWaiting: true))
    #expect(await catalog.backgroundJob(of: "other") == nil)
    var remote = ClaudeCatalog.BackgroundJob(id: "a", isBusy: true, isWaiting: false, remoteID: "session_01Ab")
    #expect(remote.liveURL?.absoluteString == "claude://code/session_01Ab")
    remote.remoteID = "session_x/../new?q=1"
    #expect(remote.liveURL == nil)
}
