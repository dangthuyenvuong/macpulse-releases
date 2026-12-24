import Darwin
import Foundation

public enum ProjectFileOperationError: LocalizedError, Equatable {
    case invalidName
    case alreadyExists(String)
    case intoItself

    public var errorDescription: String? {
        switch self {
        case .invalidName: "Tên không hợp lệ. Tên không được để trống, chứa “/”, hay là “.” hoặc “..”."
        case .alreadyExists(let name): "Đã có mục tên “\(name)” trong thư mục này."
        case .intoItself: "Không thể đưa một thư mục vào chính nó."
        }
    }
}

/// Changes to files in a project. Nothing here ever overwrites an existing item.
public enum ProjectFileOperations {
    public static func create(name: String, in directory: URL, isDirectory: Bool) throws -> URL {
        let target = try destination(name, in: directory)
        guard !exists(target) else { throw ProjectFileOperationError.alreadyExists(name) }
        if isDirectory {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        } else {
            try Data().write(to: target, options: .withoutOverwriting)
        }
        return target
    }

    public static func rename(_ url: URL, to name: String) throws -> URL {
        let target = try destination(name, in: url.deletingLastPathComponent())
        let old = url.lastPathComponent
        if old == name { return url }
        // On a case-insensitive volume a case change "exists" already.
        if old.lowercased() == name.lowercased() {
            guard Darwin.rename(url.path, target.path) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        } else {
            guard !exists(target) else { throw ProjectFileOperationError.alreadyExists(name) }
            try FileManager.default.moveItem(at: url, to: target)
        }
        return target
    }

    /// Copies an item beside itself as "name copy", "name copy 2" and so on.
    public static func duplicate(_ url: URL) throws -> URL {
        let parent = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            var name = number == 1 ? "\(base) copy" : "\(base) copy \(number)"
            if !ext.isEmpty { name += ".\(ext)" }
            let target = parent.appendingPathComponent(name)
            if !exists(target) {
                try FileManager.default.copyItem(at: url, to: target)
                return target
            }
            number += 1
        }
    }

    /// Moves an item into a folder. Moving it where it already is does nothing.
    public static func move(_ url: URL, into directory: URL) throws -> URL {
        try checkNotInside(directory, url)
        if url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path {
            return url
        }
        let target = directory.appendingPathComponent(url.lastPathComponent)
        guard !exists(target) else {
            throw ProjectFileOperationError.alreadyExists(url.lastPathComponent)
        }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// Copies an item into a folder, under a "copy" name if its own is taken.
    public static func copy(_ url: URL, into directory: URL) throws -> URL {
        try checkNotInside(directory, url)
        let target = directory.appendingPathComponent(url.lastPathComponent)
        if !exists(target) {
            try FileManager.default.copyItem(at: url, to: target)
            return target
        }
        let ext = url.pathExtension
        let base = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            var name = number == 1 ? "\(base) copy" : "\(base) copy \(number)"
            if !ext.isEmpty { name += ".\(ext)" }
            let candidate = directory.appendingPathComponent(name)
            if !exists(candidate) {
                try FileManager.default.copyItem(at: url, to: candidate)
                return candidate
            }
            number += 1
        }
    }

    private static func checkNotInside(_ directory: URL, _ item: URL) throws {
        let folder = directory.resolvingSymlinksInPath().path + "/"
        let source = item.resolvingSymlinksInPath().path + "/"
        guard !folder.hasPrefix(source) else { throw ProjectFileOperationError.intoItself }
    }

    private static func destination(_ name: String, in directory: URL) throws -> URL {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty,
              !name.contains("/"), name != ".", name != ".."
        else { throw ProjectFileOperationError.invalidName }
        return directory.appendingPathComponent(name)
    }

    /// True for a broken symbolic link too.
    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }
}
