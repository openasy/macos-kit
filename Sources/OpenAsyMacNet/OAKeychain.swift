import Foundation
import Security
import OpenAsyMacData

/// Keychain: a generic password (kSecClassGenericPassword). The service and the account are names the app gives
/// (Database Client and Schema: service `com.openasy.db`, accounts `conn:<id>:db`, `conn:<id>:ssh`). Never synced (it
/// does not go to iCloud Keychain), never in a backup.
///
/// When `accessGroup` is given and the app's `keychain-access-groups` entitlement has it, items are kept in that group
/// in the data protection keychain: apps of the same team that carry the group (Database Client and Schema) read the
/// password without asking. Without the entitlement (an unsigned debug build, unit tests) the old behaviour stays: the
/// login keychain, without a group. The entitlement needs a provisioning profile; macOS does not open a locally ad-hoc
/// signed build that carries it.
public struct OAKeychain: Sendable {
    public let service: String
    /// The access group in use; nil: no group (login keychain)
    public let accessGroup: String?

    public init(service: String, accessGroup: String? = nil) {
        let entitled = accessGroup.map { OAKeychain.entitledGroups.contains($0) } ?? false
        self.init(service: service, accessGroup: accessGroup, entitled: entitled)
    }

    /// For tests: the entitlement check is skipped
    init(service: String, accessGroup: String?, entitled: Bool) {
        self.service = service
        self.accessGroup = entitled ? accessGroup : nil
    }

    public var isShared: Bool { accessGroup != nil }

    /// The groups in the `keychain-access-groups` entitlement
    public static var entitledGroups: [String] { OAMacEntitlements.strings("keychain-access-groups") }

    func base(_ account: String) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecAttrSynchronizable as String: false]
        if let accessGroup {
            q[kSecUseDataProtectionKeychain as String] = true
            q[kSecAttrAccessGroup as String] = accessGroup
        }
        return q
    }

    @discardableResult
    public func set(_ value: String?, for account: String) -> Bool {
        guard let value, !value.isEmpty else { return delete(account) }
        let data = Data(value.utf8)
        let q = base(account)
        let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = q
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    public func get(_ account: String) -> String? { read(account, interactive: true) }

    /// `interactive: false`: if the login keychain wants to ask for permission, nil is returned without asking (used
    /// when moving items)
    func read(_ account: String, interactive: Bool) -> String? { lookup(account, interactive: interactive).value }

    func lookup(_ account: String, interactive: Bool) -> (status: OSStatus, value: String?) {
        var q = base(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        if !interactive { q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var out: AnyObject?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        guard s == errSecSuccess, let d = out as? Data else { return (s, nil) }
        return (s, String(data: d, encoding: .utf8))
    }

    public func has(_ account: String) -> Bool { get(account) != nil }

    @discardableResult
    public func delete(_ account: String) -> Bool {
        let s = SecItemDelete(base(account) as CFDictionary)
        return s == errSecSuccess || s == errSecItemNotFound
    }

    /// A one-time move: the item in `old` is written here and the old one is deleted once written. If it is already
    /// here, the old one is only deleted. True when there is no old item; when it cannot be read without asking (for
    /// example a debug build whose signature changed) it is left alone and the result is false.
    @discardableResult
    public func move(_ account: String, from old: OAKeychain) -> Bool {
        guard old.service != service || old.accessGroup != accessGroup else { return true }
        let o = old.lookup(account, interactive: false)
        if o.status == errSecItemNotFound { return true }
        if read(account, interactive: false) != nil { old.delete(account); return true }
        guard let v = o.value else { return false }
        guard set(v, for: account) else { return false }
        old.delete(account)
        return true
    }
}
