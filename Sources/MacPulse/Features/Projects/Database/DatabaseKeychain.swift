import Foundation
import MacPulseCore
import Security

/// Items in the login keychain holding database passwords.
struct DatabaseKeychain: SecretBackend {
    struct Refused: Error {
        let status: OSStatus
    }

    private let service = "MacPulse Database"

    /// The developer team this build is signed by; nil when signed ad hoc.
    static let teamID: String? = {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                  == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    /// The vault kept by this build's signer.
    static func vault() -> PasswordVault {
        guard let teamID else { return PasswordVault(backend: DatabaseKeychain()) }
        return PasswordVault(
            backend: DatabaseKeychain(), account: "\(PasswordVault.account).\(teamID)",
            oldAccount: PasswordVault.account
        )
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func read(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Refused(status: status) }
        return result as? Data
    }

    func write(_ data: Data, account: String) -> Bool {
        let value = [kSecValueData as String: data]
        let status = SecItemUpdate(query(account) as CFDictionary, value as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query(account).merging(value) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
