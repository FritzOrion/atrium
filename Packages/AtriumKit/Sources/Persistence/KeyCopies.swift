import Foundation
import GRDB
import Sealing

/// The locked copies of the owner's keys that a device knows, and what becomes of each (ADR 0025).
///
/// A copy goes only once another one was made to replace it, and holds all of its keys. The owner's key signs that list. So no
/// clock, lost answer or other device's copy decides anything, and no key that some code could open is ever lost. Of two codes
/// made without knowing of each other, both work.
///
/// A copy that goes leaves its list to the one that replaced it. So nothing that was ever replaced comes back, also from a
/// device that was offline all along.
struct KeyCopies: Equatable {
    /// Every copy that may still be the only way to a key, the latest first.
    let all: [KeyBackup]

    /// - Parameter known: Every copy that's the owner's. One can be there twice, if two devices knew different things about it.
    init(_ known: [KeyBackup]) {
        var known = Dictionary(known.map { ($0.text, $0) }, uniquingKeysWith: { $0.merged(with: $1) })
        var before: [String: KeyBackup]
        repeat {
            before = known
            known = before.mapValues { copy in copy.inheriting(from: before.values.filter(copy.covers)) }
        } while known != before
        all = known.values.filter { copy in !known.values.contains { $0.covers(copy) } }.sorted(by: >)
    }

    /// What's to do once this device has seen what the service holds.
    struct Settlement: Equatable {
        /// What this device keeps.
        var ours: KeyCopies
        /// What still has to go to the service.
        var put: [SignedKeyCopy] = []
        /// What goes from the service.
        var remove: [SignedKeyCopy] = []
        /// What the owner never signed. It's counted, never saved, and removed.
        var refused: [SignedKeyCopy] = []
        /// What this device can't check yet.
        var unchecked: [SignedKeyCopy] = []
    }

    /// The service holds a copy once for each key that signed it. This device looks after those that its own keys signed. The
    /// others belong to devices with other keys, which may know something else about the same copy.
    ///
    /// - Parameters:
    ///   - theirs: What the service holds, which nobody has checked yet.
    ///   - keyring: This device's keys, which check that, and sign what goes there.
    func settled(with theirs: [SignedKeyCopy], keyring: Keyring) throws -> Settlement {
        let checked = try Dictionary(grouping: theirs) { try $0.check(with: keyring) }
        let signed = checked[.signedByOwner] ?? []
        // It may be the last copy of a key that this device lacks. So it stays, unless a copy here was made to replace it.
        let unchecked = checked[.cannotTellYet] ?? []
        let refused = checked[.notSignedByOwner] ?? []
        let ours = KeyCopies(all + signed.map(\.unproven))
        // What's missing goes there again, or the owner's other devices might never learn of its code.
        let mine = try ours.all.flatMap { try $0.signed(with: keyring) }
        let remove =
            refused + signed.filter { !mine.contains($0) }
            + unchecked.filter { copy in !copy.namesKeyInside && ours.all.contains { $0.covers(copy.unproven) } }
        return Settlement(
            ours: ours, put: mine.filter { !theirs.contains($0) }, remove: remove, refused: refused,
            unchecked: unchecked)
    }

    // MARK: - In the database

    // The table `keyBackup`, which migrations of Atrium's own create (`AtriumDatabase`), has a row for each.

    static func read(from db: Database) throws -> KeyCopies {
        let rows = try Row.fetchAll(
            db, sql: #"SELECT "lockedKeys", "madeAt", "replaces" FROM "keyBackup" WHERE "lockedKeys" <> ''"#)
        return KeyCopies(
            rows.map { row in
                KeyBackup(
                    text: row["lockedKeys"], madeAt: Date(timeIntervalSince1970: row["madeAt"]),
                    replaces: KeyBackup.replaces(from: row["replaces"]) ?? [])
            })
    }

    /// Saves these in place of what was there.
    func save(in db: Database) throws {
        try db.execute(sql: #"DELETE FROM "keyBackup""#)
        for copy in all {
            try db.execute(
                sql: #"INSERT INTO "keyBackup" ("id", "lockedKeys", "madeAt", "replaces") VALUES (?, ?, ?, ?)"#,
                arguments: [copy.id, copy.text, copy.madeAt.timeIntervalSince1970, copy.replacesText])
        }
    }
}

extension KeyBackup {
    /// Whether this copy was made to replace `other` and holds all of its keys, so that `other` can go. That needs no code. A
    /// copy that this Atrium can't read may hold keys that nobody would notice losing, so it stays.
    fileprivate func covers(_ other: KeyBackup) -> Bool {
        guard replaces.contains(other.id), case .success(let mine) = lockedKeys,
            case .success(let others) = other.lockedKeys
        else { return false }
        return Set(mine.keyIDs).isSuperset(of: others.keyIDs)
    }

    /// The copy with what the copies that it covers had replaced. What it names already comes first, if there's too much.
    fileprivate func inheriting(from covered: [KeyBackup]) -> KeyBackup {
        let more = Set(covered.flatMap(\.replaces)).subtracting(replaces).sorted()
        return KeyBackup(
            text: text, milliseconds: milliseconds,
            replaces: replaces.union(more.prefix(Self.mostReplaces - replaces.count)))
    }

    /// The same copy, as two devices know it. Whichever way round they're merged, the result is the same.
    fileprivate func merged(with other: KeyBackup) -> KeyBackup {
        KeyBackup(
            text: text, milliseconds: max(milliseconds, other.milliseconds), replaces: replaces.union(other.replaces))
    }

    /// The copy as it travels, once for each key inside it that this device has. So whoever has one of those keys can check it,
    /// and so can whoever its code lets in. This Atrium can't read what's inside a newer one's copy, so each of its keys signs
    /// that. A damaged copy would open nothing, so it stays here.
    fileprivate func signed(with keyring: Keyring) throws -> [SignedKeyCopy] {
        let signers: [ContentKey] =
            switch lockedKeys {
            case .success(let copy): copy.keyIDs.flatMap { keyring.keys(withID: $0) }
            case .failure(.unsupportedVersion): keyring.all
            case .failure: []
            }
        return try signers.map { try SignedKeyCopy(self, signedWith: $0) }
    }
}

// MARK: - What the service says

/// A locked copy as it travels, with a signature that shows one of the owner's keys was there when a device put it
/// (`server/sync/README.md`, `/v1/key-copy`).
package struct SignedKeyCopy: Codable, Equatable, Sendable {
    package let text: String
    /// In milliseconds since 1970.
    package let madeAt: Int
    /// The copies that it was made to replace (`KeyBackup.replaces`).
    package let replaces: String
    /// See `docs/privacy/encryption-format.md`, "Signing the locked copy".
    package let signature: String

    package init(text: String, madeAt: Int, replaces: String = "", signature: String) {
        self.text = text
        self.madeAt = madeAt
        self.replaces = replaces
        self.signature = signature
    }

    init(_ copy: KeyBackup, signedWith key: ContentKey) throws {
        self.init(
            text: copy.text, madeAt: copy.milliseconds, replaces: copy.replacesText,
            signature: Keyring(current: key).sign(try copy.signedChange()))
    }

    /// The copy without what proves it. It's safe to keep only once a key of the owner's has checked it (`check(with:)`), or
    /// their code has opened it.
    var unproven: KeyBackup {
        KeyBackup(text: text, milliseconds: madeAt, replaces: KeyBackup.replaces(from: replaces) ?? [])
    }

    func check(with keyring: Keyring) throws -> SignatureCheck {
        keyring.check(signature, of: try unproven.signedChange())
    }

    /// Whether the signature says it's from a key inside the copy, as every real one is. A device that has the key can then
    /// learn from it what the copy replaced.
    fileprivate var namesKeyInside: Bool {
        guard let signer = Keyring.signer(of: signature), let copy = try? unproven.lockedKeys.get() else {
            return false
        }
        return copy.keyIDs.contains(signer)
    }
}

/// What the service holds.
package struct KeyCopyReply: Decodable, Equatable, Sendable {
    /// Its locked copies, which nobody has checked yet.
    package let copies: [SignedKeyCopy]
    /// Whether nobody used Atrium with this service before the device that asked.
    package let isFirst: Bool

    package init(copies: [SignedKeyCopy], isFirst: Bool) {
        self.copies = copies
        self.isFirst = isFirst
    }
}

/// What a device asks the service to change.
package struct KeyCopyChange: Encodable, Equatable, Sendable {
    package let put: [SignedKeyCopy]
    /// Exactly as the service holds them.
    package let remove: [SignedKeyCopy]
}

/// Why a device couldn't ask the service for its locked copies.
public enum KeyCopyProblem: Error, Equatable, Sendable {
    /// The device is signed out of sync, or has just heard that it is.
    case signedOut
    case cantConnect
    /// This device's clock is too far from the service's.
    case clockWrong
    /// Something in Atrium or the service needs fixing. The log says what.
    case failed
}

/// The way to the service's locked copies, for whoever looks after the keys. `Sync` makes one, `Encryption` asks it, and the
/// app passes it from one to the other, because neither knows the other.
public struct KeyCopyService: Sendable {
    /// Whether this device may ask.
    package let login: DeviceLogin
    /// Asks what the service holds, and settles that with this device's copies (`KeyManager.settle(with:)`).
    package let look: @Sendable (KeyManager) async throws(KeyCopyProblem) -> KeyCopyReply

    package init(
        login: DeviceLogin, look: @escaping @Sendable (KeyManager) async throws(KeyCopyProblem) -> KeyCopyReply
    ) {
        self.login = login
        self.look = look
    }
}
