import Foundation
import Sealing
import Security
import Testing

@testable import Persistence

@Suite("Key stores")
struct KeyStoreTests {
    let first = ContentKey.generate()
    let second = ContentKey.generate()
    let monday = Date(timeIntervalSince1970: 1_800_000_000)
    let tuesday = Date(timeIntervalSince1970: 1_800_086_400)

    @Test("The stand-in store keeps what's added, once")
    func inMemory() throws {
        let store = InMemoryKeyStore()
        #expect(try store.keys().isEmpty)
        try store.add(first, madeAt: monday)
        try store.add(first, madeAt: tuesday)
        try store.add(second, madeAt: tuesday)
        #expect(try store.keys() == [StoredKey(key: first, madeAt: monday), StoredKey(key: second, madeAt: tuesday)])
    }

    @Test("A key can arrive twice, as it can from iCloud Keychain")
    func arrivesTwice() throws {
        let store = InMemoryKeyStore([StoredKey(key: first, madeAt: tuesday)])
        store.arrive(first, madeAt: monday)
        #expect(try store.keys().count == 2)
    }

    @Test("The stand-in store can fail, and work again", arguments: [KeyStoreError.unavailable, .locked, .failed(-1)])
    func failing(error: KeyStoreError) throws {
        let store = InMemoryKeyStore([StoredKey(key: first, madeAt: monday)], failure: error)
        #expect(throws: error) { try store.keys() }
        #expect(throws: error) { try store.add(second, madeAt: monday) }
        store.fail(with: nil)
        #expect(try store.keys() == [StoredKey(key: first, madeAt: monday)])
    }

    @Test("Errors describe themselves without keys")
    func descriptions() {
        #expect(KeyStoreError.unavailable.description == "this build of Atrium can't use iCloud Keychain")
        #expect(KeyStoreError.failed(-25300).description == "the keychain failed with status -25300")
    }

    /// The real keychain, filed under a service of the test's own, so it never touches Atrium's keys.
    ///
    /// The keychain needs an application identifier, and `swift test` runs without one. So on the Mac it checks
    /// that the store says so. In a process with one, it checks a real round trip instead, and removes what it
    /// added.
    @Test("The keychain store says when this build can't use the keychain, and otherwise keeps keys")
    func keychain() throws {
        let service = "Atrium tests \(UUID())"
        let store = KeychainKeyStore(service: service)
        let existing: [StoredKey]
        do {
            existing = try store.keys()
        } catch {
            #expect(error == .unavailable)
            #expect(throws: KeyStoreError.unavailable) { try store.add(first, madeAt: monday) }
            return
        }
        defer {
            let testItems: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
                kSecUseDataProtectionKeychain as String: true,
            ]
            SecItemDelete(testItems as CFDictionary)
        }
        #expect(existing.isEmpty)
        try store.add(first, madeAt: monday)
        try store.add(first, madeAt: tuesday)
        try store.add(second, madeAt: tuesday)
        let keys = try store.keys()
        #expect(Set(keys.map(\.key.id)) == [first.id, second.id])
        #expect(keys.first { $0.key == first }?.madeAt == monday)
    }
}
