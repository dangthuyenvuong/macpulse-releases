import Foundation

enum MemoryFormat {
    static func bytes(_ value: UInt64) -> String {
        guard value > 0 else { return "0 GB" }
        return value.formatted(.byteCount(style: .memory))
    }
}
