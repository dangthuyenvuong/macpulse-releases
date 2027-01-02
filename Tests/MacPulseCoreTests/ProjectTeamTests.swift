import Foundation
import Testing
@testable import MacPulseCore

private func temporaryRoot() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("team-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let me = ProjectMember(login: "Alice", name: "Alice A", avatarUrl: "https://avatars.githubusercontent.com/u/1", githubId: 1)
private let info = ProjectInfo(name: "App", repository: "github.com/o/app")

@Test func registeringWritesProjectAndMemberOnce() throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ProjectTeamStore(root: root)
    #expect(try store.load() == ProjectTeam())
    #expect(!FileManager.default.fileExists(atPath: store.folder.path))

    try store.register(me, project: info)
    try store.register(me, project: ProjectInfo(name: "Renamed folder"))
    let team = try store.load()
    #expect(team.project == info)
    #expect(team.members == [me])
    #expect(FileManager.default.fileExists(atPath: store.folder.appendingPathComponent("members/alice.json").path))
}

@Test func removedMemberStaysRemovedUntilAddedAgain() throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ProjectTeamStore(root: root)
    try store.register(me, project: info)
    try store.setRole("  Dev  ", of: "alice")
    try store.remove("ALICE")
    try store.register(me, project: info)
    #expect(try store.load().active.isEmpty)

    try store.add(me)
    let member = try #require(store.load().active.first)
    #expect(member.role == "Dev")
    #expect(member.updatedAt > 0)
}

@Test func mergeKeepsNewerRecordsAndRefusesBadOnes() throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ProjectTeamStore(root: root)
    try store.register(me, project: info)
    try store.rename("Mine", fallback: info)

    let remote = ProjectTeam(
        project: ProjectInfo(name: "Theirs", updatedAt: 1),
        members: [
            ProjectMember(login: "alice", removed: true, updatedAt: 10),
            ProjectMember(login: "bob", updatedAt: 0),
            ProjectMember(login: "../escape", updatedAt: 99),
        ]
    )
    #expect(try store.merge(remote))
    var team = try store.load()
    #expect(team.project?.name == "Mine")
    #expect(team.active.map(\.login) == ["bob"])
    #expect(team.members.count == 2)
    #expect(try !store.merge(remote))

    // A later edit here is not undone by an old answer.
    try store.add(me)
    try store.merge(remote)
    team = try store.load()
    #expect(team.member("alice")?.removed == false)
}

@Test func teamFilesBehindSymlinksAreRefused() throws {
    let root = try temporaryRoot()
    let outside = try temporaryRoot()
    defer {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: outside)
    }
    try FileManager.default.createDirectory(at: root.appendingPathComponent(".macpulse"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
        at: root.appendingPathComponent(".macpulse/config"), withDestinationURL: outside
    )
    let store = ProjectTeamStore(root: root)
    #expect(throws: (any Error).self) { try store.register(me, project: info) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
}

@Test func loginsAvatarsAndGitHubAnswersAreChecked() {
    #expect(ProjectMember.isValid(login: "a-b9"))
    for bad in ["", "a/b", "a.b", "é", String(repeating: "a", count: 40)] {
        #expect(!ProjectMember.isValid(login: bad))
    }
    #expect(me.avatarURL != nil)
    #expect(ProjectMember(login: "x", avatarUrl: "https://example.com/a.png").avatarURL == nil)
    let answer = Data(#"{"login":"Alice","id":1,"name":null,"email":"a@b.c"}"#.utf8)
    #expect(GitHubAccount.parse(answer) == ProjectMember(login: "Alice", githubId: 1))
    #expect(GitHubAccount.parse(Data(#"{"message":"Not Found"}"#.utf8)) == nil)
}
