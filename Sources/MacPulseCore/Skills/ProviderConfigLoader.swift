import Foundation

public struct ConfigDocument: Hashable, Sendable {
    public let text: String
    public let isTruncated: Bool
    public let byteCount: Int

    public init(text: String, isTruncated: Bool, byteCount: Int) {
        self.text = text
        self.isTruncated = isTruncated
        self.byteCount = byteCount
    }
}

public enum ProviderConfigLoader {
    public static let maxBytes = 1_000_000

    public enum LoadError: Error, Equatable {
        case binaryFile
    }

    public static func load(at url: URL) throws -> ConfigDocument {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let byteCount = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        let isTruncated = data.count > maxBytes
        let payload = isTruncated ? data.prefix(maxBytes) : data

        if payload.prefix(4096).contains(0) {
            throw LoadError.binaryFile
        }

        return ConfigDocument(
            text: String(decoding: payload, as: UTF8.self),
            isTruncated: isTruncated,
            byteCount: byteCount
        )
    }
}
