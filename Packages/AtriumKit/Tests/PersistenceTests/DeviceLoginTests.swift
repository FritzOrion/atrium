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

        let key = try login.keyToSignIn()
        #expect(try afterRestart() == .signedOut(.neverSignedIn, tried: nil))
        try login.willTry(key)
        #expect(try afterRestart() == .signedOut(.neverSignedIn, tried: key))
        try login.signIn(with: key)
        #expect(try afterRestart() == .signedIn(key))

        login.signOut(key)
        #expect(try login.read() == .signedOut(.removed, tried: nil))
        #expect(try afterRestart() == .signedOut(.removed, tried: nil))

        let next = try login.keyToSignIn()
        #expect(next != key)
        try login.signIn(with: next)
        login.willLeave(next)
        #expect(login.signedOut == nil, "The service hasn't agreed yet")
        login.signOut(next)
        #expect(try afterRestart() == .signedOut(.byOwner, tried: nil))
    }

    @Test("A device that's in signs in again with the same key, so it stays one device in the list")
    func signsInAgain() throws {
        let login = DeviceLogin(store: store)
        let key = try login.keyToSignIn()
        try login.signIn(with: key)
        #expect(try login.keyToSignIn() == key)
        try login.willTry(key)
        #expect(try afterRestart() == .signedIn(key))
    }

    @Test("Only the key it uses can sign it out")
    func otherKey() throws {
        let login = DeviceLogin(store: store)
        let key = try login.keyToSignIn()
        try login.signIn(with: key)
        login.signOut(.newInMemory())
        #expect(try login.read() == .signedIn(key))
    }

    @Test("What can't be saved didn't happen, but a sign-out holds until Atrium starts again")
    func cantSave() throws {
        let login = DeviceLogin(store: store)
        let key = try login.keyToSignIn()
        store.fail(with: .locked)
        #expect(throws: KeyStoreError.locked) { try login.signIn(with: key) }
        #expect(login.signedOut == nil)
        store.fail(with: nil)
        try login.signIn(with: key)
        store.fail(with: .locked)
        login.signOut(key)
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
        let key = try login.keyToSignIn()
        try login.signIn(with: key)
        #expect(await changes.next() == .some(nil))
        login.signOut(key)
        #expect(await changes.next() == .removed)
    }

    @Test("A key's ID, public half and signature have the forms that the service takes")
    func forms() throws {
        let key = DeviceKey.newInMemory()
        let bytes = try #require(Data(base64Encoded: key.publicKey.standardBase64))
        #expect((bytes.count, key.publicKey.count) == (65, 87))
        #expect(key.id == DeviceKey.id(of: bytes))
        #expect(key.id.wholeMatch(of: /[0-9a-f]{64}/) != nil)
        let signature = try #require(Data(base64Encoded: try key.sign("text").standardBase64))
        #expect(
            try P256.Signing.PublicKey(x963Representation: bytes)
                .isValidSignature(.init(rawRepresentation: signature), for: Data("text".utf8)))
    }

    @Test("A key in the Secure Enclave comes back from its handle, and signs", .enabled(if: SecureEnclave.isAvailable))
    func enclave() throws {
        let key = try DeviceKey.newInEnclave()
        let again = try DeviceKey(inEnclave: key.handle)
        #expect(again == key)
        let signature = try #require(Data(base64Encoded: try again.sign("text").standardBase64))
        let bytes = try #require(Data(base64Encoded: key.publicKey.standardBase64))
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
        for login in [Login.signedOut(.neverSignedIn, tried: key), .signedIn(key), .signedOut(.byOwner, tried: nil)] {
            try store.save(login)
            #expect(try store.login() == login)
        }
        let otherHost = KeychainLoginStore(service: service, host: "other.example.com")
        #expect(try otherHost.login() == .signedOut(.neverSignedIn, tried: nil))
    }
}

extension String {
    /// The same bytes in the alphabet that Foundation reads.
    fileprivate var standardBase64: String {
        let text = replacing("-", with: "+").replacing("_", with: "/")
        return text + String(repeating: "=", count: (4 - text.count % 4) % 4)
    }
}
