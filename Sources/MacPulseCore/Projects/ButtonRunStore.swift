import Foundation

/// One press of a toolbar button, waiting for its command to end.
public struct ButtonRun: Codable, Equatable, Sendable {
    public let terminalID: UUID
    public let projectID: UUID
    /// The run item of its terminal, one per button.
    public let itemID: String
    public let title: String
    /// Close the terminal once the command succeeds. Optional: added later.
    public let closesTerminal: Bool?

    public init(terminalID: UUID, projectID: UUID, itemID: String, title: String, closesTerminal: Bool? = nil) {
        self.terminalID = terminalID
        self.projectID = projectID
        self.itemID = itemID
        self.title = title
        self.closesTerminal = closesTerminal
    }
}

/// Button runs kept on disk: the command may restart the app (`make run`), and
/// the new copy still has to say how it ended. The shell writes the exit status.
public struct ButtonRunStore: Sendable {
    private static let maxBytes = 4096
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    private func url(_ id: UUID, _ kind: String) -> URL {
        directory.appendingPathComponent("\(id.uuidString).\(kind)")
    }

    /// `script`, followed by a command that records how it ended (zsh and bash).
    public func wrap(_ script: String, terminalID: UUID) -> String {
        let file = url(terminalID, "exit").path.replacingOccurrences(of: "'", with: "'\\''")
        return "\(script); printf %s $? >| '\(file)'"
    }

    public func save(_ run: ButtonRun) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url(run.terminalID, "exit"))
        try JSONEncoder().encode(run).write(to: url(run.terminalID, "json"), options: .atomic)
    }

    public func load() -> [ButtonRun] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        return files.prefix(200).compactMap { file in
            guard file.pathExtension == "json",
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= Self.maxBytes, let data = try? Data(contentsOf: file)
            else { return nil }
            return try? JSONDecoder().decode(ButtonRun.self, from: data)
        }
    }

    /// Nil while the command has not ended.
    public func exitStatus(of terminalID: UUID) -> Int? {
        guard let text = try? String(contentsOf: url(terminalID, "exit"), encoding: .utf8) else { return nil }
        return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func remove(_ terminalID: UUID) {
        try? FileManager.default.removeItem(at: url(terminalID, "json"))
        try? FileManager.default.removeItem(at: url(terminalID, "exit"))
    }
}
