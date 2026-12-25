import Foundation

/// Where secrets are kept, such as the keychain.
public protocol SecretBackend {
    /// Nil when there is no such item. Throws when access was refused.
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, account: String) -> Bool
    func delete(_ account: String)
}

/// All database passwords in one item, read once while the app runs, so the
/// system asks for access at most once and not for every connection or click.
public final class PasswordVault {
    public static let account = "passwords"

    private let backend: SecretBackend
    private let account: String
    private let oldAccount: String?
    private var cache: [String: String]?
    private var isDenied = false
    /// Ids already looked up among the items older builds saved one by one.
    private var migrated: Set<UUID> = []

    /// `oldAccount` is read once when `account` does not exist yet. The system
    /// ties an item to the code signature that made it, and another signature
    /// is asked every time, so a new signer copies the passwords to its own item.
    public init(backend: SecretBackend, account: String = PasswordVault.account, oldAccount: String? = nil) {
        self.backend = backend
        self.account = account
        self.oldAccount = oldAccount
    }

    public func password(for id: UUID) -> String? {
        guard load() else { return nil }
        if let password = cache?[id.uuidString] { return password }
        guard migrated.insert(id).inserted,
              let data = try? backend.read(id.uuidString),
              let password = String(data: data, encoding: .utf8)
        else { return nil }
        if save(password, for: id) { backend.delete(id.uuidString) }
        return password
    }

    /// Returns false when the password could not be kept. After a refusal
    /// nothing is written, or the other passwords would be lost.
    @discardableResult
    public func save(_ password: String, for id: UUID) -> Bool {
        guard load() else { return false }
        cache?[id.uuidString] = password
        return persist()
    }

    public func remove(_ id: UUID) {
        backend.delete(id.uuidString)
        guard cache?[id.uuidString] != nil || (cache == nil && load()) else { return }
        if cache?.removeValue(forKey: id.uuidString) != nil { _ = persist() }
    }

    /// Lets the next read ask again after a refusal.
    public func retry() {
        isDenied = false
    }

    private func load() -> Bool {
        if cache != nil { return true }
        if isDenied { return false }
        do {
            var data = try backend.read(account)
            if data == nil, let oldAccount, let old = try backend.read(oldAccount) {
                data = old
                // The old item stays: only the signature that made it may delete it.
                _ = backend.write(old, account: account)
            }
            cache = data.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            return true
        } catch {
            isDenied = true
            return false
        }
    }

    private func persist() -> Bool {
        guard let cache, let data = try? JSONEncoder().encode(cache) else { return false }
        return backend.write(data, account: account)
    }
}
