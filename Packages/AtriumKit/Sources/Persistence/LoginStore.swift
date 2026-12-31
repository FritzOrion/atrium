import Foundation
import Synchronization

/// Where this device keeps its login: the keychain in the app (`KeychainLoginStore`), and memory in tests and demos
/// (`InMemoryLoginStore`).
package protocol LoginStore: Sendable {
    /// The login, which says that the device never signed in if there's none.
    func login() throws(KeyStoreError) -> Login

    /// Saves the login in place of the last one, all of it or nothing.
    func save(_ login: Login) throws(KeyStoreError)

    /// Makes a key of the kind that this store can keep. It isn't saved yet.
    func newKey() throws(KeyStoreError) -> DeviceKey
}

/// The login as a store keeps it.
struct StoredLogin: Codable {
    /// Why the device is signed out, or `nil` while it's signed in.
    private let signedOut: SignedOut?
    /// The handle of the key that it signs with, or tried to get in with.
    private let key: Data?

    init(_ login: Login) {
        switch login {
        case .signedIn(let key): (signedOut, self.key) = (nil, key.handle)
        case .signedOut(let reason, let tried): (signedOut, key) = (reason, tried?.handle)
        }
    }

    /// The login, with `read` to get its key back from the handle. A device whose key can't be used here has to sign in anew,
    /// so it counts as one that never did.
    ///
    /// - Returns: `nil` if this isn't a login that Atrium wrote.
    func login(_ read: (Data) throws -> DeviceKey) -> Login? {
        let usable = key.flatMap { try? read($0) }
        if let signedOut { return .signedOut(signedOut, tried: usable) }
        guard key != nil else { return nil }
        return usable.map { .signedIn($0) } ?? .signedOut(.neverSignedIn, tried: nil)
    }
}

/// A login in memory, for tests and demos. It never touches the keychain or the Secure Enclave.
package final class InMemoryLoginStore: LoginStore {
    private struct State {
        /// As the keychain would hold it.
        var stored: Data?
        var failure: KeyStoreError?
    }

    private let state = Mutex(State())

    package init() {}

    package func login() throws(KeyStoreError) -> Login {
        let (stored, failure) = state.withLock { ($0.stored, $0.failure) }
        if let failure { throw failure }
        guard let stored else { return .signedOut(.neverSignedIn, tried: nil) }
        guard
            let login = try? JSONDecoder().decode(StoredLogin.self, from: stored).login(DeviceKey.init(inMemory:))
        else { throw .failed(errSecDecode) }
        return login
    }

    package func save(_ login: Login) throws(KeyStoreError) {
        let stored = try? JSONEncoder().encode(StoredLogin(login))
        let failure = state.withLock { state in
            if state.failure == nil { state.stored = stored }
            return state.failure
        }
        if let failure { throw failure }
    }

    package func newKey() -> DeviceKey {
        .newInMemory()
    }

    /// Makes every read and write fail with `failure`, or work again with `nil`.
    package func fail(with failure: KeyStoreError?) {
        state.withLock { $0.failure = failure }
    }

    /// Puts something there that Atrium never wrote.
    package func damage() {
        state.withLock { $0.stored = Data("noise".utf8) }
    }
}
