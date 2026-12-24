import Foundation

public enum SkillStoreError: Error, Equatable, LocalizedError {
    case invalidName(String)
    case alreadyExists(String)
    case missingSkillFile
    case readOnly
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let reason): reason
        case .alreadyExists(let path): "A skill already exists at \(path)."
        case .missingSkillFile: "SKILL.md was not found."
        case .readOnly: "This skill is read-only."
        case .writeFailed(let reason): reason
        }
    }
}

/// File operations for skills. Deletes go to the Trash unless the skill is a
/// symlink, in which case only the link is removed.
public struct SkillStore: Sendable {
    public enum DeleteOutcome: Sendable, Equatable {
        case trashed(URL)
        case removedLink(URL)
        case blocked(String)
        case failed(String)
    }

    public typealias TrashHandler = @Sendable (URL) throws -> URL

    private let trashHandler: TrashHandler

    public init(trashHandler: @escaping TrashHandler = SkillStore.systemTrash) {
        self.trashHandler = trashHandler
    }

    public static func systemTrash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?) ?? url
    }

    public static func slugError(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Tên skill không được để trống." }
        if name.hasPrefix(".") { return "Tên skill không được bắt đầu bằng dấu chấm." }
        if name.count > 64 { return "Tên skill tối đa 64 ký tự." }

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        if name.unicodeScalars.contains(where: { !allowed.contains($0) }) {
            return "Tên skill chỉ gồm chữ thường, số, dấu gạch ngang hoặc gạch dưới."
        }
        return nil
    }

    @discardableResult
    public func create(
        in root: URL,
        name: String,
        description: String,
        body: String
    ) throws -> URL {
        let slug = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = Self.slugError(slug) {
            throw SkillStoreError.invalidName(error)
        }

        let fileManager = FileManager.default
        let directory = root.appendingPathComponent(slug, isDirectory: true)
        let skillFile = directory.appendingPathComponent("SKILL.md")

        guard directory.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else {
            throw SkillStoreError.invalidName("Đường dẫn không hợp lệ.")
        }

        if fileManager.fileExists(atPath: directory.path) {
            throw SkillStoreError.alreadyExists(directory.path)
        }

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let content = SkillDocument.compose(
                name: slug,
                description: description,
                body: body
            )
            try content.write(to: skillFile, atomically: true, encoding: .utf8)
        } catch {
            try? fileManager.removeItem(at: directory)
            throw SkillStoreError.writeFailed(error.localizedDescription)
        }

        return directory
    }

    public func save(text: String, to skillFile: URL) throws {
        guard FileManager.default.fileExists(atPath: skillFile.path) else {
            throw SkillStoreError.missingSkillFile
        }
        do {
            try text.write(to: skillFile, atomically: true, encoding: .utf8)
        } catch {
            throw SkillStoreError.writeFailed(error.localizedDescription)
        }
    }

    public func delete(_ skill: Skill) -> DeleteOutcome {
        if skill.isReadOnly {
            return .blocked("Skill tích hợp sẵn chỉ đọc.")
        }

        let fileManager = FileManager.default
        let skillFile = skill.directory.appendingPathComponent("SKILL.md")
        guard fileManager.fileExists(atPath: skillFile.path) else {
            return .failed("Không tìm thấy SKILL.md.")
        }

        do {
            if skill.isLinked {
                try fileManager.removeItem(at: skill.directory)
                return .removedLink(skill.directory)
            }
            return .trashed(try trashHandler(skill.directory))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
