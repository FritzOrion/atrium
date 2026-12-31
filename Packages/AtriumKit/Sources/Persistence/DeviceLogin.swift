import Core
import Observation
import Synchronization

/// How this device stands with the sync service.
package enum Login: Equatable, Sendable {
    /// It signs every request with this key.
    case signedIn(DeviceKey)
    /// It asks nothing. `tried` is the key of its last try to sign in, if there was one since. The service may know that
    /// key, because the answer can have been lost.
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
    private struct State {
        /// `nil` until the store has been read.
        var login: Login?
        /// The key whose device the owner is signing out here, so an answer that says it's out means that.
        var leaving: DeviceKey?
    }

    private let store: any LoginStore
    private let state = Mutex(State())
    private let registrar = ObservationRegistrar()

    package init(store: any LoginStore) {
        self.store = store
    }

    /// Why the device is signed out, or `nil` while it's signed in, and before the store has been read.
    package var signedOut: SignedOut? {
        registrar.access(self, keyPath: \.signedOut)
        guard case .signedOut(let reason, _) = state.withLock({ $0.login }) else { return nil }
        return reason
    }

    /// How the device stands. It reads the store the first time, so don't call it on the main thread.
    @discardableResult
    package func read() throws(KeyStoreError) -> Login {
        if let login = state.withLock({ $0.login }) { return login }
        let stored = try store.login()
        let login = state.withLock { state in
            // Someone else may have been quicker, and gone on from there.
            let login = state.login ?? stored
            state.login = login
            return login
        }
        tellObservers()
        return login
    }

    // MARK: - Signing in

    /// The key to sign in with: a new one, unless the device is signed in already. Then it stays one device in the list.
    package func keyToSignIn() throws(KeyStoreError) -> DeviceKey {
        if case .signedIn(let key) = state.withLock({ $0.login }) { return key }
        return try store.newKey()
    }

    /// Saves that the service is about to hear of `key`.
    package func willTry(_ key: DeviceKey) throws(KeyStoreError) {
        try change { login in
            guard case .signedOut(let reason, _) = login else { return nil }
            return .signedOut(reason, tried: key)
        }
    }

    /// The service knows `key` now.
    package func signIn(with key: DeviceKey) throws(KeyStoreError) {
        try change { _ in .signedIn(key) }
    }

    // MARK: - Signing out

    /// The owner asks to sign out here. If the service's answer is lost, a sync can be the first to hear that it's done.
    package func willLeave(_ key: DeviceKey) {
        state.withLock { $0.leaving = key }
    }

    /// The service no longer takes `key`. Nothing changes if the device has signed in with another one since: the answer to an
    /// old request can come late.
    package func signOut(_ key: DeviceKey) {
        let failure = state.withLock { state -> KeyStoreError? in
            guard state.login == .signedIn(key) else { return nil }
            let login = Login.signedOut(state.leaving == key ? .byOwner : .removed, tried: nil)
            state.login = login
            do throws(KeyStoreError) {
                try store.save(login)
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

    /// Saves what `next` makes of the login, unless that's `nil`. Nobody else changes it meanwhile.
    private func change(_ next: (Login) -> Login?) throws(KeyStoreError) {
        try state.withLock { state throws(KeyStoreError) in
            guard let login = next(state.login ?? .signedOut(.neverSignedIn, tried: nil)) else { return }
            try store.save(login)
            state.login = login
        }
        tellObservers()
    }

    private func tellObservers() {
        registrar.withMutation(of: self, keyPath: \.signedOut) {}
    }
}
