import Core
import Foundation
import GRDB
import Sealing

/// Looks after the content keys on this device (ADR 0018).
///
/// - It reads the keys from the key store (iCloud Keychain in the app) and gives them to the database
///   (`SealingKeys`). The oldest key seals new values. A tie goes to the lowest key ID, so every device
///   that has the same keys picks the same one.
/// - When keys arrive, it opens the rows that waited for them, in the background, in batches.
/// - It makes the first key, on the first device.
/// - It locks a copy of the keys with the recovery code (`KeyBackup`), and gets them back with it.
/// - It settles the copies here with those on the sync service (`KeyCopies`). It never asks the service anything itself.
///
/// It never deletes a key, and the database keeps every key it has had while Atrium runs, even if one
/// disappears from the store.
public actor KeyManager {
    private let store: any KeyStore
    private let database: any DatabaseWriter
    private let keys: SealingKeys
    private let mirror: SealedMirror
    private let now: @Sendable () -> Date

    /// The keys the database has, oldest first.
    private var loaded: [StoredKey] = []
    /// The copies on the sync service that this device couldn't check when it last looked. One may open a key that's missing
    /// here.
    private var uncheckedThere: [SignedKeyCopy] = []
    /// The pass that opens waiting rows, while one runs.
    private var opening: Task<Void, Never>?
    /// Whether another pass should run once this one ends, because more rows might now open.
    private var openAgain = false

    /// - Parameters:
    ///   - store: Where the keys live.
    ///   - database: The database that `AtriumDatabase.open(at:keys:migrator:mirror:)` returned, opened with `keys`
    ///     and `mirror`.
    ///   - now: The clock, which tests set.
    public init(
        store: any KeyStore,
        database: any DatabaseWriter,
        keys: SealingKeys,
        mirror: SealedMirror,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.database = database
        self.keys = keys
        self.mirror = mirror
        self.now = now
    }

    // MARK: - Keys

    /// Reads the key store and the locked copy, and gives the database any keys that arrived. When keys
    /// arrive, rows that waited for them open in the background.
    ///
    /// Atrium calls it at launch, every few seconds while it waits for a key, and when the app becomes active.
    ///
    /// - Throws: `KeyManagerError.database` if the database can't be read.
    @discardableResult
    public func refresh() async throws(KeyManagerError) -> KeyState {
        let copies = try await readCopies()
        let stored: [StoredKey]
        do {
            stored = try store.keys()
        } catch {
            let keys: KeyState.Keys = loaded.isEmpty ? .unreadable(error) : .present(loaded.map(\.key.id))
            return KeyState(keys: keys, backup: backupState(copies))
        }

        let all = Self.ordered(loaded + stored)
        if all != loaded {
            let arrived = all.contains { key in !loaded.contains { $0.key == key.key } }
            loaded = all
            if let current = all.first {
                keys.update(Keyring(current: current.key, previous: all.dropFirst().map(\.key)))
                Log.data.notice("Keys on this device: \(all.count, privacy: .public), current \(current.key.id)")
            }
            if arrived { openWaitingRows() }
        }
        let keys: KeyState.Keys = loaded.isEmpty ? .missing : .present(loaded.map(\.key.id))
        return KeyState(keys: keys, backup: backupState(copies))
    }

    /// Makes the first content key, on the owner's first device, and stores it.
    ///
    /// If a key has arrived meanwhile, it keeps that one and makes none: two keys would work, but the owner
    /// would need a new recovery code that holds both.
    ///
    /// - Throws: `KeyManagerError.keyStore` if the key can't be stored.
    @discardableResult
    public func makeFirstKey() async throws(KeyManagerError) -> KeyState {
        let state = try await refresh()
        guard case .missing = state.keys else { return state }
        do {
            try store.add(.generate(), madeAt: now())
        } catch {
            throw .keyStore(error)
        }
        return try await refresh()
    }

    // MARK: - The recovery code

    /// Locks every key on this device with `code`, and saves the copy. It replaces every other that this device knows, but one
    /// that holds a key the new one lacks stays as well (`KeyCopies`).
    ///
    /// Atrium calls it only once the owner has checked that they wrote the code down, so a code nobody kept never works.
    ///
    /// - Throws: `KeyManagerError.noKeys` without a key, `.tooManyKeys` with more than a copy holds, and
    ///   `.database` if the copy can't be saved.
    @discardableResult
    public func saveRecoveryCode(_ code: RecoveryCode) async throws(KeyManagerError) -> KeyState {
        try await refresh()
        guard !loaded.isEmpty, let keyring = keys.keyring else { throw .noKeys }
        let lockedKeys: LockedKeys
        do {
            lockedKeys = try LockedKeys.lock(loaded.map(\.key), with: code)
        } catch .invalidKeyCount(let count) {
            throw .tooManyKeys(count)
        } catch {
            throw .lockedKeys(error)
        }
        let date = now()
        do {
            try await database.write { [uncheckedThere] db in
                // The key for one of those on the service may have come since the last look. It replaces none that it still
                // can't check: such a copy holds a key that this one lacks, or someone else wrote it.
                let copies = try KeyCopies.read(from: db).settled(with: uncheckedThere, keyring: keyring).ours.all
                let made = KeyBackup(lockedKeys, madeAt: date, replacing: copies)
                try KeyCopies(copies + [made]).save(in: db)
            }
        } catch {
            Log.data.error("Saving the locked copy of the keys failed: \(String(describing: error))")
            throw .database
        }
        Log.data.notice("Saved a locked copy of \(lockedKeys.keyIDs.count, privacy: .public) keys")
        return try await refresh()
    }

    /// Unlocks one of this device's locked copies with `code`, or one of the sync service's, and stores the keys inside on this
    /// device, and so in iCloud Keychain.
    ///
    /// - Parameter there: What the service holds. This device can't check a signature before it has a key, so these are kept
    ///   out of the database until the code has opened a copy.
    /// - Throws: `KeyManagerError.noBackup` if there's no locked copy, `.lockedKeys` if none can be read or `code` opens
    ///   none, and `.keyStore` if the keys can't be stored.
    @discardableResult
    package func recover(
        with code: RecoveryCode, orFrom there: [SignedKeyCopy] = []
    ) async throws(KeyManagerError) -> KeyState {
        let copies = try await readCopies().all + there.map(\.unproven)
        let (opened, recovered) = try Self.unlock(copies, with: code)
        // It's kept before its keys are. If storing them stops halfway, this device still knows that one is missing.
        let copy = try await keep(opened, from: there, opening: recovered)
        try store(recovered, from: copy)
        try await refresh()
        // Now there's a key to check the service's copies with. If saving one fails, the next look saves it.
        _ = try? await settle(with: there)
        return try await refresh()
    }

    /// Unlocks one of `backups` with `code`, and stores its keys on this device, and so in iCloud Keychain. It's for locked
    /// copies from somewhere else, such as a backup file (`KeyBackup.read(fromBackupAt:)`). It doesn't save them.
    ///
    /// - Throws: `KeyManagerError.noBackup` if there are none, `.lockedKeys` if none can be read or `code` opens none, and
    ///   `.keyStore` if the keys can't be stored.
    @discardableResult
    public func recover(with code: RecoveryCode, from backups: [KeyBackup]) async throws(KeyManagerError) -> KeyState {
        let (copy, recovered) = try Self.unlock(backups, with: code)
        try store(recovered, from: copy)
        return try await refresh()
    }

    private func store(_ recovered: [ContentKey], from backup: KeyBackup) throws(KeyManagerError) {
        // The copy doesn't say when its keys were made. Dates just before the code was made keep the copy's
        // order, so the key that sealed new values when the code was made still does.
        for (index, key) in recovered.enumerated() {
            do {
                try store.add(key, madeAt: backup.madeAt.addingTimeInterval(Double(index - recovered.count)))
            } catch {
                throw .keyStore(error)
            }
        }
        Log.data.notice("Recovered \(recovered.count, privacy: .public) keys with the recovery code")
    }

    /// Saves a copy that the owner's code has just opened with the keys inside it.
    ///
    /// - Parameter there: What the service holds. Someone may have changed what stands beside a text there, so that counts only
    ///   if one of the keys inside signed it.
    /// - Returns: The copy with what's known about it.
    private func keep(
        _ copy: KeyBackup, from there: [SignedKeyCopy], opening keys: [ContentKey]
    ) async throws(KeyManagerError) -> KeyBackup {
        guard let current = keys.first else { return copy }
        let date = now()
        do {
            let keyring = Keyring(current: current, previous: Array(keys.dropFirst()))
            let signed = try there.filter { try $0.text == copy.text && $0.check(with: keyring) == .signedByOwner }
            return try await database.write { db in
                let ours = try KeyCopies.read(from: db).all
                var known = (ours + signed.map(\.unproven)).filter { $0.text == copy.text }
                // Nobody signed the date, so its keys count as new here. The oldest key seals what the owner types, and nobody
                // else may choose that one.
                if known.isEmpty { known = [KeyBackup(text: copy.text, madeAt: date)] }
                try KeyCopies(ours + known).save(in: db)
                return KeyCopies(known).all.first ?? copy
            }
        } catch {
            Log.data.error("Saving the locked copy that the code opened failed: \(String(describing: error))")
            throw .database
        }
    }

    /// Checks that `code` opens a locked copy that still counts (`KeyCopies`), without changing anything.
    ///
    /// - Throws: `KeyManagerError.noBackup` if there's no locked copy, and `.lockedKeys` if none can be read
    ///   or `code` opens none.
    public func check(_ code: RecoveryCode) async throws(KeyManagerError) {
        _ = try Self.unlock(try await readCopies().all, with: code)
    }

    // MARK: - The sync service's locked copies

    /// Whether the code of one of these copies may open a key that isn't here. A new code can't replace that one. It counts the
    /// copies on this device, and those that the service had when this device last looked.
    package func mayNeedOlderCode() async throws(KeyManagerError) -> Bool {
        let here = Set(loaded.map(\.key.id))
        return try await (readCopies().all + uncheckedThere.map(\.unproven)).contains { copy in
            switch copy.lockedKeys {
            case .success(let copy): !here.isSuperset(of: copy.keyIDs)
            case .failure(.unsupportedVersion): true
            case .failure: false
            }
        }
    }

    /// Settles this device's locked copies with those on the sync service, `there`, as `KeyCopies` says. It saves what's new,
    /// and counts those that the owner never signed. Without a key it does nothing, because it can't check or sign.
    ///
    /// - Returns: What the service has to change, if anything.
    package func settle(with there: [SignedKeyCopy]) async throws(KeyManagerError) -> KeyCopyChange? {
        guard let keyring = keys.keyring else { return nil }
        let date = now()
        do {
            let settlement = try await database.write { db in
                let ours = try KeyCopies.read(from: db)
                let settlement = try ours.settled(with: there, keyring: keyring)
                if settlement.ours != ours { try settlement.ours.save(in: db) }
                for copy in settlement.refused {
                    try RefusedChanges.record(
                        KeyBackup.column, copy.unproven.time, of: KeyBackup.address, at: date, in: db)
                }
                // Nothing that SQLite reports changes with it (`SealedMirror.localChanges(in:)`).
                if !settlement.refused.isEmpty { try db.notifyChanges(in: Table(SyncState.table)) }
                return settlement
            }
            uncheckedThere = settlement.unchecked

            guard !settlement.put.isEmpty || !settlement.remove.isEmpty else { return nil }
            return KeyCopyChange(put: settlement.put, remove: settlement.remove)
        } catch {
            Log.data.error("Settling the locked copies of the keys failed: \(String(describing: error))")
            throw .database
        }
    }

    // MARK: - Rows that wait for a key

    /// Opens the rows that wait, in the background, in batches (`SealedMirror.openWaitingRows(in:batchSize:)`).
    /// If a pass is running, another runs after it, so rows that started to wait meanwhile get their turn.
    ///
    /// `refresh()` starts one when keys arrive. Atrium's sync engine will start one after each page of changes from
    /// other devices too (ADR 0024).
    public func openWaitingRows() {
        guard opening == nil else {
            openAgain = true
            return
        }
        opening = Task {
            repeat {
                openAgain = false
                do {
                    let opened = try await mirror.openWaitingRows(in: database)
                    if opened > 0 { Log.data.notice("Opened \(opened, privacy: .public) rows that waited") }
                } catch is CancellationError {
                    break
                } catch {
                    Log.data.error("Opening rows that waited failed: \(String(describing: error))")
                }
            } while openAgain
            opening = nil
        }
    }

    /// Waits until no pass is running. Tests use it.
    public func waitUntilWaitingRowsOpened() async {
        while let opening {
            await opening.value
        }
    }

    // MARK: - Helpers

    /// The keys without repeats, oldest first, with a tie going to the lowest key ID. A key that's there more
    /// than once counts from its earliest date.
    static func ordered(_ keys: [StoredKey]) -> [StoredKey] {
        var unique: [StoredKey] = []
        for key in keys {
            if let index = unique.firstIndex(where: { $0.key == key.key }) {
                if key.madeAt < unique[index].madeAt { unique[index] = key }
            } else {
                unique.append(key)
            }
        }
        return unique.sorted { ($0.madeAt, $0.key.id.rawValue) < ($1.madeAt, $1.key.id.rawValue) }
    }

    /// How the locked copies stand against this device's keys: whether each holds all that the device does, and the other way
    /// round. It reads only their key IDs, which needs no code. A copy whose IDs were changed doesn't open, which `check(_:)`
    /// shows.
    private func backupState(_ copies: KeyCopies) -> KeyState.Backup {
        guard let latest = copies.all.first else { return .none }
        let held = copies.all.compactMap { try? $0.lockedKeys.get().keyIDs }
        let here = Set(loaded.map(\.key.id))
        if held.isEmpty { return .unreadable(madeAt: latest.madeAt) }
        if !here.isSuperset(of: held.joined()) { return .missingKey(madeAt: latest.madeAt) }
        guard held.allSatisfy(here.isSubset(of:)) else { return .incomplete(madeAt: latest.madeAt) }
        return .complete(madeAt: latest.madeAt)
    }

    private func readCopies() async throws(KeyManagerError) -> KeyCopies {
        do {
            return try await database.read(KeyCopies.read)
        } catch {
            Log.data.error("Reading the locked copies of the keys failed: \(String(describing: error))")
            throw .database
        }
    }

    /// Tries `code` on each copy, the later ones first, and gives the one that it opens with the keys inside.
    private static func unlock(
        _ copies: [KeyBackup], with code: RecoveryCode
    ) throws(KeyManagerError) -> (KeyBackup, [ContentKey]) {
        var failure = KeyManagerError.noBackup
        // The service has one more than once, if more than one key signed it.
        for copy in Dictionary(copies.map { ($0.text, $0) }, uniquingKeysWith: max).values.sorted(by: >) {
            do {
                return (copy, try copy.lockedKeys.get().unlock(with: code))
            } catch {
                // A wrong code says more to the owner than a copy that someone damaged on the service.
                if failure == .noBackup || error == .wrongCode { failure = .lockedKeys(error) }
            }
        }
        throw failure
    }
}

/// What a device knows about its keys and their locked copy (`KeyManager.refresh()`).
public struct KeyState: Equatable, Sendable {
    public enum Keys: Equatable, Sendable {
        /// The key store can't be read: this build can't use iCloud Keychain, the keychain is locked, or it
        /// failed.
        case unreadable(KeyStoreError)
        /// No key has reached this device yet.
        case missing
        /// The IDs of the keys on this device. The first seals new values.
        case present([KeyID])
    }

    public enum Backup: Equatable, Sendable {
        /// There's no locked copy yet.
        case none
        /// The locked copy holds every key on this device. `madeAt` is when its code was made.
        case complete(madeAt: Date)
        /// The locked copy lacks a key this device has, such as a second key made by mistake. A new code would lock a copy that
        /// holds them all.
        case incomplete(madeAt: Date)
        /// The locked copy holds a key that isn't on this device: it hasn't arrived yet, or getting the keys back stopped
        /// halfway. The code brings it back. A new code wouldn't cover it.
        case missingKey(madeAt: Date)
        /// The locked copy can't be read: a newer Atrium made it, or it's damaged.
        case unreadable(madeAt: Date)
    }

    public var keys: Keys
    public var backup: Backup

    public init(keys: Keys, backup: Backup) {
        self.keys = keys
        self.backup = backup
    }
}

/// Why `KeyManager` couldn't do what it was asked.
///
/// The descriptions never include keys, codes or personal data, so they're safe to log (CLAUDE.md rule 6).
public enum KeyManagerError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The key store failed.
    case keyStore(KeyStoreError)
    /// Atrium's database failed. The log has the details.
    case database
    /// There's no key to lock.
    case noKeys
    /// There are more keys than one locked copy holds.
    case tooManyKeys(Int)
    /// There's no locked copy of the keys.
    case noBackup
    /// The locked copy can't be read, or the code doesn't open it.
    case lockedKeys(LockedKeysError)

    public var description: String {
        switch self {
        case .keyStore(let error): "the key store failed: \(error)"
        case .database: "Atrium's database failed"
        case .noKeys: "there's no key to lock"
        case .tooManyKeys(let count): "\(count) keys are more than one locked copy holds"
        case .noBackup: "there's no locked copy of the keys"
        case .lockedKeys(let error): "the locked copy of the keys: \(error)"
        }
    }
}
