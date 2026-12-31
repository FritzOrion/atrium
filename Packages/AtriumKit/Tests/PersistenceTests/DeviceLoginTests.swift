import CryptoKit
import Foundation
import Security
import Testing

@testable import Persistence

@Suite("This device's login")
struct DeviceLoginTests {
    let store = InMemoryLoginStore()

    /// What Atrium knows after it starts again.
    func afterRestart() throws -> Login {
        try DeviceLogin(store: store).read()
    }

    @Test("Atrium knows how it stands after it starts again, at every step of getting in and out")
    func restarts() throws {
        #expect(try afterRestart() == .signedOut(.neverSignedIn, tried: nil))
        let login = DeviceLogin(store: store)
        #expect(login.signedOut == nil, "Nobody has looked yet")
        try login.read()
        #expect(login.signedOut == .neverSignedIn)

        var key = try login.keyToTry()
        #expect(try afterRestart() == .signedOut(.neverSignedIn, tried: key))
        try login.signIn(with: key)
        #expect(try afterRestart() == .signedIn(key))

        for reason in [SignedOut.removed, .byOwner] {
            login.signOut(key, reason)
            #expect(try login.read() == .signedOut(reason, tried: nil))
            #expect(try afterRestart() == .signedOut(reason, tried: nil))
            let next = try login.keyToTry()
            #expect(next != key)
            #expect(try afterRestart() == .signedOut(reason, tried: next))
            key = next
            try login.signIn(with: key)
        }
    }

    @Test("A device keeps its key until that's signed out, however often it tries, also at the same time")
    func oneKey() async throws {
        let login = DeviceLogin(store: store)
        let tries = try await withThrowingTaskGroup { group in
            for _ in 0..<50 { group.addTask { try login.keyToTry() } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        let key = try #require(tries.first)
        #expect(tries.allSatisfy { $0 == key })
        #expect(try DeviceLogin(store: store).keyToTry() == key)
        try login.signIn(with: key)
        #expect(try login.keyToTry() == key)
        #expect(try afterRestart() == .signedIn(key))
    }

    @Test("A key that can't be saved is never tried, and a login that can't be read is replaced")
    func cantSaveTry() throws {
        store.fail(with: .locked)
        let login = DeviceLogin(store: store)
        #expect(throws: KeyStoreError.locked) { try login.keyToTry() }
        store.fail(with: nil)
        store.damage()
        #expect(throws: KeyStoreError.self) { try login.read() }
        let key = try login.keyToTry()
        #expect(try afterRestart() == .signedOut(.neverSignedIn, tried: key))
    }

    @Test("Only the key it uses can sign it out")
    func otherKey() throws {
        let login = DeviceLogin(store: store)
        let key = try login.keyToTry()
        try login.signIn(with: key)
        login.signOut(.newInMemory(), .removed)
        #expect(try login.read() == .signedIn(key))
    }

    @Test("An answer about a key from before doesn't bring that key back")
    func lateAnswer() throws {
        let login = DeviceLogin(store: store)
        let old = try login.keyToTry()
        login.signOut(old, .removed)
        #expect(try !login.signIn(with: old))
        #expect(try login.read() == .signedOut(.neverSignedIn, tried: nil))
        let key = try login.keyToTry()
        #expect(try !login.signIn(with: old))
        #expect(try login.signIn(with: key))
        #expect(try login.signIn(with: old), "The device is in, and that's what counts")
        #expect(try login.read() == .signedIn(key))
        #expect(try afterRestart() == .signedIn(key))
    }

    @Test("A key that was removed before it got in here is forgotten, and why the device is out stays")
    func removedUnheard() throws {
        let login = DeviceLogin(store: store)
        let key = try login.keyToTry()
        login.signOut(.newInMemory(), .removed)
        #expect(try login.read() == .signedOut(.neverSignedIn, tried: key))
        login.signOut(key, .removed)
        #expect(try login.read() == .signedOut(.neverSignedIn, tried: nil))
        #expect(try afterRestart() == .signedOut(.neverSignedIn, tried: nil))
    }

    @Test("What can't be saved didn't happen, but a sign-out holds until Atrium starts again")
    func cantSave() throws {
        let login = DeviceLogin(store: store)
        let key = try login.keyToTry()
        store.fail(with: .locked)
        #expect(throws: KeyStoreError.locked) { try login.signIn(with: key) }
        #expect(login.signedOut == .neverSignedIn)
        store.fail(with: nil)
        try login.signIn(with: key)
        store.fail(with: .locked)
        login.signOut(key, .removed)
        #expect(login.signedOut == .removed)
        store.fail(with: nil)
        // The service then refuses the key once more.
        #expect(try afterRestart() == .signedIn(key))
    }

    @Test("Screens hear of every change")
    func observed() async throws {
        let login = DeviceLogin(store: store)
        var changes = Observations({ login.signedOut }).makeAsyncIterator()
        #expect(await changes.next() == .some(nil))
        try login.read()
        #expect(await changes.next() == .neverSignedIn)
        let key = try login.keyToTry()
        try login.signIn(with: key)
        #expect(await changes.next() == .some(nil))
        login.signOut(key, .removed)
        #expect(await changes.next() == .removed)
    }

    @Test("A device whose key can't be used, such as once it was erased and restored, has to sign in anew")
    func unusableKey() throws {
        struct Unusable: Error {}
        let key = DeviceKey.newInMemory()
        for (login, read) in [
            (Login.signedIn(key), Login.signedOut(.neverSignedIn, tried: nil)),
            (.signedOut(.removed, tried: key), .signedOut(.removed, tried: nil)),
        ] {
            #expect(StoredLogin(login).login { _ in throw Unusable() } == read)
            #expect(StoredLogin(login).login(DeviceKey.init(inMemory:)) == login)
        }
    }

    @Test("A key's ID, public half and signature have the forms that the service takes")
    func forms() throws {
        let key = DeviceKey.newInMemory()
        let bytes = try #require(Data(base64URL: key.publicKey))
        #expect((bytes.count, key.publicKey.count) == (65, 87))
        #expect(key.id == DeviceKey.id(of: bytes))
        #expect(key.id.wholeMatch(of: /[0-9a-f]{64}/) != nil)
        let signature = try #require(Data(base64URL: try key.sign("text")))
        #expect(
            try P256.Signing.PublicKey(x963Representation: bytes)
                .isValidSignature(.init(rawRepresentation: signature), for: Data("text".utf8)))
    }

    @Test("A key in the Secure Enclave comes back from its handle, and signs", .enabled(if: SecureEnclave.isAvailable))
    func enclave() throws {
        let key = try DeviceKey.newInEnclave()
        let again = try DeviceKey(inEnclave: key.handle)
        #expect(again == key)
        // A handle that isn't this Secure Enclave's own reads as a key that can't sign.
        var foreign = key.handle
        foreign[foreign.endIndex - 1] ^= 1
        #expect(throws: (any Error).self) { try DeviceKey(inEnclave: foreign) }
        let signature = try #require(Data(base64URL: try again.sign("text")))
        let bytes = try #require(Data(base64URL: key.publicKey))
        #expect(
            try P256.Signing.PublicKey(x963Representation: bytes)
                .isValidSignature(.init(rawRepresentation: signature), for: Data("text".utf8)))
    }

    /// The real keychain, under a service name of the test's own, so it never touches Atrium's items. As for the content keys
    /// (`KeyStoreTests`), `swift test` can only check that the store says it can't be used.
    @Test("The keychain store says when this build can't use the keychain, and otherwise keeps the login of each host")
    func keychain() throws {
        let service = "Atrium tests \(UUID())"
        let store = KeychainLoginStore(service: service, host: "sync.example.com")
        do {
            #expect(try store.login() == .signedOut(.neverSignedIn, tried: nil))
        } catch {
            #expect(error == .unavailable)
            #expect(throws: KeyStoreError.unavailable) { try store.save(.signedOut(.removed, tried: nil)) }
            return
        }
        defer {
            let testItems: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecUseDataProtectionKeychain as String: true,
            ]
            SecItemDelete(testItems as CFDictionary)
        }
        let key = try store.newKey()
        for login in [
            Login.signedOut(.neverSignedIn, tried: key), .signedIn(key),
            .signedOut(.byOwner, tried: nil),
        ] {
            try store.save(login)
            #expect(try store.login() == login)
        }
        let otherHost = KeychainLoginStore(service: service, host: "other.example.com")
        #expect(try otherHost.login() == .signedOut(.neverSignedIn, tried: nil))
    }
}
