import CryptoKit
import Foundation
import Security

/// Keeps this device's login for one sync service in the keychain.
///
/// It's one generic password item, whose account is the service's host. So a build for another host starts signed out there,
/// and keeps this login for when it returns. The item is
/// - **on this device only.** It never syncs through iCloud Keychain, and no backup brings it to another device. Its key
///   works only in this device's Secure Enclave anyway.
/// - **readable after the device's first unlock,** so a sync in the background can sign.
/// - **in the data protection keychain,** on the Mac too, as the content keys are (`KeychainKeyStore`). It has a service
///   name of its own, so nothing here ever reads or changes those.
package struct KeychainLoginStore: LoginStore {
    private let item: KeychainItem

    package init(host: String) {
        self.init(service: "Atrium sync login", host: host)
    }

    /// A login filed under another service name. Only tests use one, so they never touch the app's.
    init(service: String, host: String) {
        item = KeychainItem(service: service, account: host)
    }

    package func login() throws(KeyStoreError) -> Login {
        guard let stored = try item.read() else { return .signedOut(.neverSignedIn, tried: nil) }
        guard
            let login = try? JSONDecoder().decode(StoredLogin.self, from: stored).login(DeviceKey.init(inEnclave:))
        else { throw .failed(errSecDecode) }
        return login
    }

    package func save(_ login: Login) throws(KeyStoreError) {
        guard let stored = try? JSONEncoder().encode(StoredLogin(login)) else { throw .failed(errSecParam) }
        try item.write(stored)
    }

    package func newKey() throws(KeyStoreError) -> DeviceKey {
        guard SecureEnclave.isAvailable else { throw .unavailable }
        do {
            return try .newInEnclave()
        } catch {
            throw .failed(errSecInternalError)
        }
    }
}

/// One item of the data protection keychain that stays on this device.
private struct KeychainItem {
    let service: String
    let account: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    func read() throws(KeyStoreError) -> Data? {
        var query = query
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            try Keychain.checkAvailable()
            return nil
        }
        try Keychain.check(status)
        return result as? Data
    }

    func write(_ data: Data) throws(KeyStoreError) {
        let changes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        guard status == errSecItemNotFound else { return try Keychain.check(status) }
        try Keychain.check(SecItemAdd(query.merging(changes) { $1 } as CFDictionary, nil))
    }
}
