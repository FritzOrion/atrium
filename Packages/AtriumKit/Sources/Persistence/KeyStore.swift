import Foundation
import Sealing
import Synchronization

/// Where the content keys live (ADR 0018): iCloud Keychain in the app (`KeychainKeyStore`), and memory in
/// tests and previews (`InMemoryKeyStore`).
///
/// A store only ever adds keys. Atrium never deletes one on its own, because every value it sealed would stop
/// opening.
public protocol KeyStore: Sendable {
    /// Every key in the store, with when it was made. The same key may be there more than once, such as after
    /// two devices both restored it with the recovery code.
    func keys() throws(KeyStoreError) -> [StoredKey]

    /// Adds `key`, made at `madeAt`. Adding a key that's already there does nothing.
    func add(_ key: ContentKey, madeAt: Date) throws(KeyStoreError)
}

/// A content key, and when it was made. The oldest key seals new values (`KeyManager`).
public struct StoredKey: Equatable, Sendable {
    public let key: ContentKey
    public let madeAt: Date

    public init(key: ContentKey, madeAt: Date) {
        self.key = key
        self.madeAt = madeAt
    }
}

/// Why the key store couldn't be read or written.
public enum KeyStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    /// This build of Atrium can't use iCloud Keychain. That needs an app signed through the Apple Developer
    /// Program, with its keychain entitlements.
    case unavailable
    /// The keychain stays locked until the device is first unlocked after it starts.
    case locked
    /// The keychain failed with this status.
    case failed(Int32)

    public var description: String {
        switch self {
        case .unavailable: "this build of Atrium can't use iCloud Keychain"
        case .locked: "the keychain is locked until the device is first unlocked"
        case .failed(let status): "the keychain failed with status \(status)"
        }
    }
}

/// A key store in memory, for tests and previews. It never touches the keychain.
public final class InMemoryKeyStore: KeyStore {
    private let state: Mutex<State>

    private struct State {
        var keys: [StoredKey]
        var readFailure: KeyStoreError?
        var addFailure: KeyStoreError?
        /// How many keys it still takes before `addFailure`.
        var addsLeft = 0
    }

    /// - Parameters:
    ///   - keys: The keys it starts with.
    ///   - failure: An error every read and write throws, to stand in for a keychain that fails.
    public init(_ keys: [StoredKey] = [], failure: KeyStoreError? = nil) {
        state = Mutex(State(keys: keys, readFailure: failure, addFailure: failure))
    }

    public func keys() throws(KeyStoreError) -> [StoredKey] {
        let (keys, failure) = state.withLock { ($0.keys, $0.readFailure) }
        if let failure { throw failure }
        return keys
    }

    public func add(_ key: ContentKey, madeAt: Date) throws(KeyStoreError) {
        let failure = state.withLock { state -> KeyStoreError? in
            if state.addsLeft > 0 { state.addsLeft -= 1 } else if let failure = state.addFailure { return failure }
            if !state.keys.contains(where: { $0.key == key }) {
                state.keys.append(StoredKey(key: key, madeAt: madeAt))
            }
            return nil
        }
        if let failure { throw failure }
    }

    /// Adds a key as iCloud Keychain would when it brings one from another device, without the checks of
    /// `add(_:madeAt:)`. Tests and previews use it to stand in for that.
    public func arrive(_ key: ContentKey, madeAt: Date) {
        state.withLock { $0.keys.append(StoredKey(key: key, madeAt: madeAt)) }
    }

    /// Makes every read and write fail with `failure`, or work again with `nil`.
    public func fail(with failure: KeyStoreError?) {
        state.withLock {
            $0.readFailure = failure
            $0.addFailure = failure
        }
    }

    /// Makes adding a key fail with `failure`, while reading still works, or work again with `nil`.
    ///
    /// - Parameter count: How many keys it still takes first.
    public func failWhenAdding(with failure: KeyStoreError?, after count: Int = 0) {
        state.withLock {
            $0.addFailure = failure
            $0.addsLeft = count
        }
    }
}
