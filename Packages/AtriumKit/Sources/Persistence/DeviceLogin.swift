import Core
import Observation
import Synchronization

/// How this device stands with the sync service.
package enum Login: Equatable, Sendable {
    /// It signs every request with this key.
    case signedIn(DeviceKey)
    /// It asks nothing. `tried` is the key that it last tried to get in with, if there was a try since. The service may know
    /// it, because the answer can have been lost.
    case signedOut(SignedOut, tried: DeviceKey?)
}

/// Why this device is signed out of sync.
public enum SignedOut: String, Codable, Sendable {
    /// It never signed in to this service.
    case neverSignedIn
    /// The owner signed out here.
    case byOwner
    /// The service no longer takes its key, because the owner removed it on another device.
    case removed
}

/// This device's login, for everyone here who asks the service something. It reads the store once, and saves every change
/// there, so Atrium still knows after it starts again. It can be observed.
///
/// A key that's signed out is forgotten, because the service never takes it again.
package final class DeviceLogin: Sendable, Observable {
    private let store: any LoginStore
    /// `nil` until the store has been read.
    private let current = Mutex<Login?>(nil)
    private let registrar = ObservationRegistrar()

    package init(store: any LoginStore) {
        self.store = store
    }

    /// Why the device is signed out, or `nil` while it's signed in, and before the store has been read.
    package var signedOut: SignedOut? {
        registrar.access(self, keyPath: \.signedOut)
        guard case .signedOut(let reason, _) = current.withLock(\.self) else { return nil }
        return reason
    }

    /// How the device stands. It reads the store the first time, so don't call it on the main thread.
    @discardableResult
    package func read() throws(KeyStoreError) -> Login {
        if let login = current.withLock(\.self) { return login }
        let stored = try store.login()
        let login = current.withLock { login in
            // Someone else may have been quicker, and gone on from there.
            let now = login ?? stored
            login = now
            return now
        }
        tellObservers()
        return login
    }

    // MARK: - Changes

    /// The key to get in with. It's the one that the service may know already, if there is one. Otherwise it's a new one, which
    /// is saved before the service hears of it. Two tries at once get the same one. So the device is listed once.
    package func keyToTry() throws(KeyStoreError) -> DeviceKey {
        // If the login can't be read, the owner wants to get in all the same.
        _ = try? read()
        let key = try current.withLock { login throws(KeyStoreError) in
            var reason = SignedOut.neverSignedIn
            switch login {
            case .signedIn(let key), .signedOut(_, tried: let key?): return key
            case .signedOut(let earlier, tried: nil): reason = earlier
            case nil: break
            }
            let key = try store.newKey()
            try Self.save(.signedOut(reason, tried: key), in: store, as: &login)
            return key
        }
        tellObservers()
        return key
    }

    /// The service let `key` in. Nothing changes if the device uses another one since: the answer to an old request can come
    /// late, when that key was removed already.
    ///
    /// - Returns: Whether the device is in, with this key or a later one.
    @discardableResult
    package func signIn(with key: DeviceKey) throws(KeyStoreError) -> Bool {
        let isIn = try current.withLock { login throws(KeyStoreError) in
            switch login {
            case .signedOut(_, tried: key): try Self.save(.signedIn(key), in: store, as: &login)
            case .signedIn: break
            default: return false
            }
            return true
        }
        tellObservers()
        return isIn
    }

    /// The service no longer takes `key`, and says why. Nothing changes if the device uses another one since: the answer to an
    /// old request can come late.
    package func signOut(_ key: DeviceKey, _ reason: SignedOut) {
        let failure = current.withLock { login -> KeyStoreError? in
            let next: Login
            switch login {
            case .signedIn(key): next = .signedOut(reason, tried: nil)
            // It never got in here, so what was true before still is.
            case .signedOut(let earlier, tried: key): next = .signedOut(earlier, tried: nil)
            default: return nil
            }
            login = next
            do throws(KeyStoreError) {
                try store.save(next)
                return nil
            } catch {
                return error
            }
        }
        // Then the next start finds the old key, asks with it, and hears this again.
        if let failure { Log.sync.error("Atrium couldn't save that it's signed out: \(failure, privacy: .public)") }
        tellObservers()
    }

    // MARK: - Helpers

    private static func save(
        _ next: Login, in store: any LoginStore, as login: inout Login?
    ) throws(KeyStoreError) {
        try store.save(next)
        login = next
    }

    private func tellObservers() {
        registrar.withMutation(of: self, keyPath: \.signedOut) {}
    }
}
