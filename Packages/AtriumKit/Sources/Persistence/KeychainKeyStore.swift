import Foundation
import Sealing
import Security

/// Keeps the content keys in iCloud Keychain, which brings them to the owner's other devices end-to-end
/// encrypted (ADR 0017, 0018).
///
/// Each key is a generic password item:
/// - **synchronizable,** so iCloud Keychain syncs it
/// - **readable after the device's first unlock,** so Atrium can open data in the background
/// - **in the data protection keychain,** on the Mac too, which synchronizable items need
/// - **with a random account,** so adding a key never replaces another. Its label names the key's ID.
/// - **with when it was made,** in its generic attribute
///
/// It needs an application identifier, which the app gets when a team signs it (`Config/Private.xcconfig`). A
/// Mac build without a team has none, and every call throws `KeyStoreError.unavailable`. Xcode gives simulator
/// builds a stand-in, so the simulator's keychain works.
///
/// Without one, the keychain doesn't fail a read: it finds nothing, as if there were no key yet. Only
/// writes fail. So when a read finds nothing, the store checks whether it could write
/// (`Keychain.checkAvailable()`).
public struct KeychainKeyStore: KeyStore {
    /// The keychain service that Atrium's content keys are filed under.
    let service: String

    public init() {
        self.init(service: "Atrium content keys")
    }

    /// A store filed under another service. Only tests use one, so they never touch the app's keys.
    init(service: String) {
        self.service = service
    }

    public func keys() throws(KeyStoreError) -> [StoredKey] {
        var query = itemsQuery
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            try Keychain.checkAvailable()
            return []
        }
        try Keychain.check(status)
        guard let items = result as? [[String: Any]] else { throw .failed(errSecInternalError) }
        return items.compactMap(Self.storedKey)
    }

    public func add(_ key: ContentKey, madeAt: Date) throws(KeyStoreError) {
        guard try !keys().contains(where: { $0.key == key }) else { return }
        var item = itemsQuery
        item[kSecAttrSynchronizable as String] = true
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        item[kSecAttrAccount as String] = UUID().uuidString
        item[kSecAttrLabel as String] = "Atrium content key \(key.id)"
        item[kSecAttrGeneric as String] = Data(String(madeAt.timeIntervalSince1970).utf8)
        item[kSecValueData as String] = key.rawRepresentation
        try Keychain.check(SecItemAdd(item as CFDictionary, nil))
    }

    /// The attributes every item of this store has.
    private var itemsQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// The key in an item, or `nil` if the item doesn't hold a 256-bit key. Atrium never writes such an item, so
    /// it skips one rather than fail.
    private static func storedKey(from item: [String: Any]) -> StoredKey? {
        guard let data = item[kSecValueData as String] as? Data,
            let key = try? ContentKey(rawRepresentation: data)
        else { return nil }
        let written = (item[kSecAttrGeneric as String] as? Data)
            .flatMap { Double(String(decoding: $0, as: UTF8.self)) }
            .map { Date(timeIntervalSince1970: $0) }
        let created = item[kSecAttrCreationDate as String] as? Date
        return StoredKey(key: key, madeAt: written ?? created ?? .distantPast)
    }
}

/// What every use of the keychain needs.
enum Keychain {
    /// Throws `KeyStoreError.unavailable` if this process can't write to the keychain, as when it lacks the
    /// keychain entitlements.
    ///
    /// It updates the items of a service that has none, so it changes nothing. The keychain answers that no
    /// item matches, or, without the entitlements, that one is missing.
    static func checkAvailable() throws(KeyStoreError) {
        let noItems: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Atrium keychain check \(UUID())",
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecUseDataProtectionKeychain as String: true,
        ]
        let status = SecItemUpdate(noItems as CFDictionary, [kSecAttrLabel as String: "Atrium"] as CFDictionary)
        if status == errSecItemNotFound { return }
        try check(status)
    }

    static func check(_ status: OSStatus) throws(KeyStoreError) {
        switch status {
        case errSecSuccess: return
        case errSecMissingEntitlement, errSecNotAvailable: throw .unavailable
        case errSecInteractionNotAllowed: throw .locked
        default: throw .failed(status)
        }
    }
}
