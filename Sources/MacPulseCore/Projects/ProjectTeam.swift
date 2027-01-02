import Foundation

// A project's details and members, kept in `.macpulse/config` and shared through
// git and the sync server. The field names are the server's.

public struct ProjectInfo: Codable, Equatable, Sendable {
    public var name: String
    /// The Git remote as "host/owner/name", without credentials.
    public var repository: String
    /// Milliseconds since 1970. Zero was filled in by MacPulse and loses to any edit.
    public var updatedAt: Int

    public init(name: String, repository: String = "", updatedAt: Int = 0) {
        self.name = name
        self.repository = repository
        self.updatedAt = updatedAt
    }
}

public struct ProjectMember: Codable, Equatable, Sendable, Identifiable {
    public var login: String
    public var name: String
    public var avatarUrl: String
    public var githubId: Int?
    public var role: String
    /// A removed member stays as a marker, so neither sync nor git brings it back.
    public var removed: Bool
    public var updatedAt: Int

    public var id: String { login.lowercased() }
    public var displayName: String { name.isEmpty ? login : name }

    /// Records may come from anyone, so only GitHub's own pictures are loaded.
    public var avatarURL: URL? {
        guard let url = URL(string: avatarUrl), url.scheme == "https",
              url.host == "avatars.githubusercontent.com" else { return nil }
        return url
    }

    public init(
        login: String, name: String = "", avatarUrl: String = "", githubId: Int? = nil,
        role: String = "", removed: Bool = false, updatedAt: Int = 0
    ) {
        self.login = login
        self.name = name
        self.avatarUrl = avatarUrl
        self.githubId = githubId
        self.role = role
        self.removed = removed
        self.updatedAt = updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        login = try values.decode(String.self, forKey: .login)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        avatarUrl = try values.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        githubId = try values.decodeIfPresent(Int.self, forKey: .githubId)
        role = try values.decodeIfPresent(String.self, forKey: .role) ?? ""
        removed = try values.decodeIfPresent(Bool.self, forKey: .removed) ?? false
        updatedAt = try values.decodeIfPresent(Int.self, forKey: .updatedAt) ?? 0
    }

    /// GitHub's form. A login also names the member's file.
    public static func isValid(login: String) -> Bool {
        (1...39).contains(login.utf8.count)
            && login.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// The server's limits.
    var isAcceptable: Bool {
        Self.isValid(login: login) && name.unicodeScalars.count <= 200
            && avatarUrl.unicodeScalars.count <= 500 && role.unicodeScalars.count <= 80
    }
}

public struct ProjectTeam: Codable, Equatable, Sendable {
    public var project: ProjectInfo?
    public var members: [ProjectMember]

    public init(project: ProjectInfo? = nil, members: [ProjectMember] = []) {
        self.project = project
        self.members = members
    }

    public var active: [ProjectMember] {
        members.filter { !$0.removed }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    public func member(_ login: String) -> ProjectMember? {
        members.first { $0.id == login.lowercased() }
    }
}

/// One file for the project and one for each member, so two people who join on
/// their own machines do not conflict in git. Symlinks are refused.
public struct ProjectTeamStore: Sendable, Equatable {
    /// `.macpulse/config`.
    public let folder: URL

    static let fileLimit = 16 * 1024
    static let memberLimit = 500

    public init(root: URL) {
        folder = root.appendingPathComponent(".macpulse/config", isDirectory: true)
    }

    private var projectFile: URL { folder.appendingPathComponent("project.json") }
    private var membersFolder: URL { folder.appendingPathComponent("members", isDirectory: true) }
    private func file(_ id: String) -> URL { membersFolder.appendingPathComponent("\(id).json") }

    public static func now() -> Int { Int(Date().timeIntervalSince1970 * 1000) }

    public func load() throws -> ProjectTeam {
        try refuseLinks(membersFolder)
        var team = ProjectTeam(project: read(ProjectInfo.self, projectFile))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: membersFolder.path)) ?? []
        for name in names.filter({ $0.hasSuffix(".json") }).sorted().prefix(Self.memberLimit) {
            let id = String(name.dropLast(5))
            if let member = read(ProjectMember.self, file(id)), member.isAcceptable, member.id == id {
                team.members.append(member)
            }
        }
        return team
    }

    private func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard (try? refuseLinks(url)) != nil,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? Int ?? .max) <= Self.fileLimit,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save(_ info: ProjectInfo) throws {
        if read(ProjectInfo.self, projectFile) != info { try write(info, to: projectFile) }
    }

    private func save(_ member: ProjectMember) throws {
        guard member.isAcceptable else { throw CocoaError(.fileWriteInvalidFileName) }
        if read(ProjectMember.self, file(member.id)) != member { try write(member, to: file(member.id)) }
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        try refuseLinks(url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try (encoder.encode(value) + Data("\n".utf8)).write(to: url, options: .atomic)
    }

    /// Checks `url` and everything between it and the project folder.
    private func refuseLinks(_ url: URL) throws {
        let top = folder.deletingLastPathComponent().deletingLastPathComponent().pathComponents.count
        var current = url
        while current.pathComponents.count > top {
            if (try? FileManager.default.attributesOfItem(atPath: current.path))?[.type] as? FileAttributeType == .typeSymbolicLink {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: current.path])
            }
            current.deleteLastPathComponent()
        }
    }

    /// Fills in what MacPulse knows by itself: the project, and the person at this
    /// computer. A member who was removed is not added again.
    public func register(_ account: ProjectMember?, project: ProjectInfo) throws {
        let team = try load()
        if team.project == nil { try save(project) }
        guard let account else { return }
        guard var member = team.member(account.login) else {
            var added = account
            added.updatedAt = 0
            try save(added)
            return
        }
        guard !member.removed else { return }
        let before = member
        if !account.name.isEmpty { member.name = account.name }
        if !account.avatarUrl.isEmpty { member.avatarUrl = account.avatarUrl }
        member.githubId = account.githubId ?? member.githubId
        guard member != before else { return }
        member.updatedAt = Self.after(before.updatedAt)
        try save(member)
    }

    /// Newer than what it replaces, even when another machine's clock is ahead.
    private static func after(_ previous: Int) -> Int { max(now(), previous + 1) }

    public func add(_ account: ProjectMember) throws {
        let previous = try load().member(account.login)
        var member = account
        member.role = previous?.role ?? account.role
        member.removed = false
        member.updatedAt = Self.after(previous?.updatedAt ?? 0)
        try save(member)
    }

    public func setRole(_ role: String, of login: String) throws {
        try edit(login) { $0.role = String(role.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(80)) }
    }

    public func remove(_ login: String) throws {
        try edit(login) { $0.removed = true }
    }

    private func edit(_ login: String, _ change: (inout ProjectMember) -> Void) throws {
        guard var member = try load().member(login) else { return }
        let before = member
        change(&member)
        guard member != before else { return }
        member.updatedAt = Self.after(before.updatedAt)
        try save(member)
    }

    public func rename(_ name: String, fallback: ProjectInfo) throws {
        let previous = try load().project
        var info = previous ?? fallback
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(200))
        guard !name.isEmpty, name != info.name else { return }
        info.name = name
        info.updatedAt = Self.after(info.updatedAt)
        try save(info)
    }

    /// Takes the server's merged records, except those edited here since.
    /// Returns whether anything was written.
    @discardableResult
    public func merge(_ remote: ProjectTeam) throws -> Bool {
        let local = try load()
        var changed = false
        if let info = remote.project, info.name.unicodeScalars.count <= 200,
           info.repository.unicodeScalars.count <= 500,
           info != local.project, info.updatedAt >= local.project?.updatedAt ?? 0 {
            try save(info)
            changed = true
        }
        var count = local.members.count
        for member in remote.members where member.isAcceptable {
            let mine = local.member(member.login)
            guard member != mine, member.updatedAt >= mine?.updatedAt ?? 0 else { continue }
            if mine == nil {
                guard count < Self.memberLimit else { continue }
                count += 1
            }
            try save(member)
            changed = true
        }
        return changed
    }
}
