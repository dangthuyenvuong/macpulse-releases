import Foundation

/// Where a skill directory lives. Read-only roots are provider-managed.
public enum SkillRootKind: String, CaseIterable, Hashable, Sendable {
    case user
    case shared
    case synced
    case builtIn

    public var isReadOnly: Bool { self == .builtIn }
}

public struct SkillRootDefinition: Hashable, Sendable {
    public let url: URL
    public let kind: SkillRootKind

    public init(url: URL, kind: SkillRootKind = .user) {
        self.url = url
        self.kind = kind
    }
}

public struct ProviderConfigFile: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let url: URL

    public init(title: String, url: URL) {
        self.id = url.standardizedFileURL.path
        self.title = title
        self.url = url
    }
}

public enum ProviderProjectSource: Hashable, Sendable {
    /// Folder names encode an absolute path, e.g. `Users-me-Documents-app`.
    case encodedDirectories(URL)
    /// Claude Code project folders containing JSONL sessions with a `cwd` field.
    case claudeProjects(URL)
    /// Codex rollout sessions whose `session_meta` payload contains `cwd`.
    case codexSessions(URL)
    /// Gemini CLI project JSON files with `projectResources...gitFolder.folderUri`.
    case geminiProjects(URL)

    public var url: URL {
        switch self {
        case .encodedDirectories(let url),
             .claudeProjects(let url),
             .codexSessions(let url),
             .geminiProjects(let url):
            url
        }
    }
}

public struct SkillProviderDefinition: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let roots: [SkillRootDefinition]
    public let configFiles: [ProviderConfigFile]
    public let projectSources: [ProviderProjectSource]

    public init(
        id: String,
        name: String,
        roots: [SkillRootDefinition],
        configFiles: [ProviderConfigFile] = [],
        projectSources: [ProviderProjectSource] = []
    ) {
        self.id = id
        self.name = name
        self.roots = roots
        self.configFiles = configFiles
        self.projectSources = projectSources
    }
}

/// A skill discovered on disk. `directory` keeps the path that was actually
/// found (which may be a symlink); `id` uses the resolved canonical path.
public struct Skill: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let summary: String?
    public let directory: URL
    public let skillFile: URL
    public let rootURL: URL
    public let providerID: String
    public let providerName: String
    public let rootKind: SkillRootKind
    public let isLinked: Bool
    public let modifiedAt: Date?

    public init(
        id: String,
        name: String,
        summary: String?,
        directory: URL,
        skillFile: URL,
        rootURL: URL,
        providerID: String,
        providerName: String,
        rootKind: SkillRootKind,
        isLinked: Bool,
        modifiedAt: Date?
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.directory = directory
        self.skillFile = skillFile
        self.rootURL = rootURL
        self.providerID = providerID
        self.providerName = providerName
        self.rootKind = rootKind
        self.isLinked = isLinked
        self.modifiedAt = modifiedAt
    }

    public var isReadOnly: Bool { rootKind.isReadOnly }
    public var isSynced: Bool { rootKind == .synced }
}

public struct SkillProviderGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let rootPaths: [String]
    public let configFiles: [ProviderConfigFile]
    public let projectSources: [ProviderProjectSource]
    public let isDetected: Bool
    public let skills: [Skill]

    public init(
        id: String,
        name: String,
        rootPaths: [String],
        configFiles: [ProviderConfigFile] = [],
        projectSources: [ProviderProjectSource] = [],
        isDetected: Bool,
        skills: [Skill]
    ) {
        self.id = id
        self.name = name
        self.rootPaths = rootPaths
        self.configFiles = configFiles
        self.projectSources = projectSources
        self.isDetected = isDetected
        self.skills = skills
    }
}

public struct SkillCatalog: Hashable, Sendable {
    public let groups: [SkillProviderGroup]
    public let unreadablePaths: [String]

    public init(groups: [SkillProviderGroup], unreadablePaths: [String] = []) {
        self.groups = groups
        self.unreadablePaths = unreadablePaths
    }

    public var allSkills: [Skill] { groups.flatMap(\.skills) }
    public var skillCount: Int { groups.reduce(0) { $0 + $1.skills.count } }
    public var detectedGroups: [SkillProviderGroup] { groups.filter(\.isDetected) }
    public var undetectedGroups: [SkillProviderGroup] { groups.filter { !$0.isDetected } }
}
