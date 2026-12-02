import Foundation
import Security

/// Passwords live only in the Keychain — never UserDefaults / plists.
///
/// Every item is a generic password under one service (`Brand.keychainService`),
/// marked `AfterFirstUnlockThisDeviceOnly`: readable by background refresh after the
/// first unlock, and never copied to backups or to another device.
/// Save functions return false if the Keychain refused the write, so callers can tell the user.
enum KeychainStore {
    private static let service = Brand.keychainService
    private static func passwordKey(_ account: String) -> String { "imap:\(account.lowercased())" }
    @discardableResult
    static func savePassword(_ password: String, account: String) -> Bool {
        let key = passwordKey(account)
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        var attrs = base
        attrs[kSecValueData as String] = Data(password.utf8)
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }
    static func password(account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: passwordKey(account),
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func deletePassword(account: String) {
        // Delete both normalised and legacy as-typed keys.
        for key in Set([passwordKey(account), "imap:\(account)"]) {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key]
            SecItemDelete(q as CFDictionary)
        }
    }
    /// iOS keeps Keychain items after an app is deleted, but deletes its UserDefaults.
    /// So on the first launch of a fresh install there can be an app password or
    /// sign-in token left over from an earlier install. Erase those, so "delete the
    /// app" really removes your credentials (as the privacy policy says).
    /// An upgrade keeps its credentials: an existing saved account counts as "not fresh".
    /// Returns true if it purged.
    @discardableResult
    static func purgeLeftoversIfFreshInstall(defaults: UserDefaults = .standard,
                                             accountKey: String = "mailAccount.v1") -> Bool {
        let markerKey = "keychain.installMarker"
        guard !defaults.bool(forKey: markerKey) else { return false }
        defaults.set(true, forKey: markerKey)
        if defaults.object(forKey: accountKey) != nil { return false }   // upgrade from an older build
        deleteAll()
        return true
    }
    /// Delete every item for this app's Keychain service (Erase All).
    static func deleteAll() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service]
        SecItemDelete(q as CFDictionary)
    }
}

extension KeychainStore {
    /// Generic Keychain item (used for OAuth tokens). Same service, this device only.
    @discardableResult
    static func saveData(_ data: Data, key: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: Brand.keychainService,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        var attrs = base
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }
    static func data(key: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: Brand.keychainService,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
    static func deleteData(key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: Brand.keychainService,
                                kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
    }
}

/// The account settings (server names, ports, user name, folder, sign-in method).
/// No secrets here, so UserDefaults is fine; the password/token is in KeychainStore.
enum AccountStore {
    private static let key = "mailAccount.v1"
    static func load() -> MailAccount {
        guard let d = UserDefaults.standard.data(forKey: key),
              let a = try? JSONDecoder().decode(MailAccount.self, from: d) else { return MailAccount() }
        return a
    }
    static func save(_ a: MailAccount) {
        if let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: key) }
    }
}
