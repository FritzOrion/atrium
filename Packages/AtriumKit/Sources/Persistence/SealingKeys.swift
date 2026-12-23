import Sealing
import Synchronization

/// The keys Atrium's database seals and opens values with.
///
/// The keys can arrive or change while the database is open, for example when iCloud Keychain brings the
/// key to a new device. SQLite calls the sealing functions from any connection, so this is thread-safe.
public final class SealingKeys: Sendable {
    private let state: Mutex<Keyring?>

    /// - Parameter keyring: The keys, or `nil` if they haven't reached this device yet.
    public init(_ keyring: Keyring? = nil) {
        state = Mutex(keyring)
    }

    /// The keys, or `nil` before they reach this device. Without them, saving synced data fails and
    /// synced values wait to be opened (ADR 0017).
    public var keyring: Keyring? {
        state.withLock { $0 }
    }

    /// Replaces the keys. Statements that run afterwards, on any connection, use the new ones.
    public func update(_ keyring: Keyring?) {
        state.withLock { $0 = keyring }
    }
}

/// The error `atrium_seal` raises when Atrium's key isn't on this device yet. Saving synced data fails rather than
/// syncing it unsealed (ADR 0017).
public struct KeyUnavailableError: Error, Sendable, CustomStringConvertible {
    public init() {}

    public var description: String {
        "Atrium's encryption key isn't on this device yet, so this change can't be saved."
    }
}
