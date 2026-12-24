import Foundation

/// Walks every provider's global skill roots and returns a provider-grouped catalog.
public enum SkillDiscovery {
    public static let maxDepth = 5
    public static let maxHeaderBytes = 16_384

    public static func scan(
        providers: [SkillProviderDefinition] = SkillProviderRegistry.providers(),
        fileManager: FileManager = .default
    ) -> SkillCatalog {
        var groups: [SkillProviderGroup] = []
        var unreadablePaths: [String] = []

        for provider in providers {
            var seen = Set<String>()
            var skills: [Skill] = []
            var detected = providerIsDetected(provider, fileManager: fileManager)

            for root in provider.roots {
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: root.url.path, isDirectory: &isDirectory),
                      isDirectory.boolValue
                else { continue }

                detected = true
                var visited = Set<String>()
                scanDirectory(
                    root.url,
                    depth: 0,
                    root: root,
                    provider: provider,
                    fileManager: fileManager,
                    visited: &visited,
                    seen: &seen,
                    skills: &skills,
                    unreadablePaths: &unreadablePaths
                )
            }

            groups.append(
                SkillProviderGroup(
                    id: provider.id,
                    name: provider.name,
                    rootPaths: provider.roots.map { $0.url.path },
                    configFiles: provider.configFiles,
                    projectSources: provider.projectSources,
                    isDetected: detected,
                    skills: skills.sorted {
                        $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    }
                )
            )
        }

        return SkillCatalog(groups: groups, unreadablePaths: unreadablePaths)
    }

    private static func scanDirectory(
        _ directory: URL,
        depth: Int,
        root: SkillRootDefinition,
        provider: SkillProviderDefinition,
        fileManager: FileManager,
        visited: inout Set<String>,
        seen: inout Set<String>,
        skills: inout [Skill],
        unreadablePaths: inout [String]
    ) {
        guard depth <= maxDepth else { return }

        let resolved = directory.resolvingSymlinksInPath().standardizedFileURL
        guard visited.insert(resolved.path).inserted else { return }

        let contents: [URL]
        do {
            contents = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isSymbolicLinkKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            unreadablePaths.append(directory.path)
            return
        }

        let sorted = contents.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        for child in sorted {
            let component = child.lastPathComponent
            if component == "node_modules" { continue }

            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: child.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else { continue }

            let skillFile = child.appendingPathComponent("SKILL.md")
            if fileManager.fileExists(atPath: skillFile.path) {
                appendSkill(
                    directory: child,
                    skillFile: skillFile,
                    root: root,
                    provider: provider,
                    seen: &seen,
                    skills: &skills
                )
            } else {
                scanDirectory(
                    child,
                    depth: depth + 1,
                    root: root,
                    provider: provider,
                    fileManager: fileManager,
                    visited: &visited,
                    seen: &seen,
                    skills: &skills,
                    unreadablePaths: &unreadablePaths
                )
            }
        }
    }

    private static func appendSkill(
        directory: URL,
        skillFile: URL,
        root: SkillRootDefinition,
        provider: SkillProviderDefinition,
        seen: inout Set<String>,
        skills: inout [Skill]
    ) {
        let canonical = directory.resolvingSymlinksInPath().standardizedFileURL.path
        guard seen.insert(canonical).inserted else { return }

        let header = readHeader(skillFile)
        let document = header.map { SkillDocument.parse($0) }
        let isLinked = (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
        let modifiedAt = try? skillFile
            .resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate

        skills.append(
            Skill(
                id: canonical,
                name: document?.name ?? directory.lastPathComponent,
                summary: document?.summary,
                directory: directory,
                skillFile: skillFile,
                rootURL: root.url,
                providerID: provider.id,
                providerName: provider.name,
                rootKind: root.kind,
                isLinked: isLinked,
                modifiedAt: modifiedAt
            )
        )
    }

    private static func readHeader(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxHeaderBytes) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func providerIsDetected(
        _ provider: SkillProviderDefinition,
        fileManager: FileManager
    ) -> Bool {
        if provider.roots.contains(where: { fileManager.fileExists(atPath: $0.url.path) }) {
            return true
        }
        if provider.configFiles.contains(where: { fileManager.fileExists(atPath: $0.url.path) }) {
            return true
        }
        return provider.projectSources.contains {
            fileManager.fileExists(atPath: $0.url.path)
        }
    }
}

/// Loads a full SKILL.md from disk with a size cap.
public enum SkillDocumentLoader {
    public static let maxBytes = 1_000_000

    public static func load(at url: URL) throws -> SkillDocument {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        let isTruncated = data.count > maxBytes
        let payload = isTruncated ? data.prefix(maxBytes) : data
        let text = String(decoding: payload, as: UTF8.self)
        return SkillDocument.parse(text, isTruncated: isTruncated)
    }
}
