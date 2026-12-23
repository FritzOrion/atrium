import Foundation

// CryptoKit exists only on Apple platforms, so locking and unlocking do too. Reading the text is portable.
#if canImport(CryptoKit)
import CryptoKit
#endif

/// The copy of the content keys that Atrium keeps in iCloud, locked with the recovery code (ADR 0018):
/// `hqr1.<key IDs>.<base64 of the AES-GCM box>`.
///
/// A device that can't get the keys from iCloud Keychain unlocks it with the owner's code. The format is in
/// `docs/privacy/encryption-format.md` ("The locked copy of the keys"). Data in iCloud depends on it, so a
/// change needs a new version, and the specification changes with it.
public struct LockedKeys: Equatable, Sendable {
    /// The first part of every locked copy.
    static let version = "hqr1"
    /// The most keys one copy holds.
    public static let maximumKeyCount = 16
    /// How many bytes each key takes inside.
    static let keyLength = 32

    /// The IDs of the keys inside, in order. The first is the key that seals new values. Anyone can read
    /// them, so Atrium can tell which keys a copy holds without the code.
    public let keyIDs: [KeyID]
    /// AES-GCM's combined box: the nonce, then the ciphertext, then the tag.
    let box: Data

    init(keyIDs: [KeyID], box: Data) {
        self.keyIDs = keyIDs
        self.box = box
    }

    /// The copy as it's stored and synced.
    public var text: String {
        "\(Self.header(for: keyIDs)).\(box.base64EncodedString())"
    }

    /// The text before the last `.`: the version and the key IDs, joined by `+`. The box authenticates it,
    /// so the IDs can't be changed without the code.
    static func header(for keyIDs: [KeyID]) -> String {
        "\(version).\(keyIDs.map(\.rawValue).joined(separator: "+"))"
    }

    /// Reads a locked copy's text. Only text that `text` could have produced is accepted.
    ///
    /// - Throws: `LockedKeysError.unsupportedVersion` for a copy from a newer Atrium, and `.malformed` for
    ///   anything else that isn't a locked copy.
    public init(parsing text: String) throws(LockedKeysError) {
        guard text.utf8.count <= Self.maximumTextLength else { throw .malformed }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts[0] == Self.version else {
            throw Self.isVersion(parts[0]) ? .unsupportedVersion(String(parts[0])) : .malformed
        }
        guard parts.count == 3 else { throw .malformed }

        let ids = parts[1].split(separator: "+", omittingEmptySubsequences: false).map { KeyID(rawValue: String($0)) }
        guard (1...Self.maximumKeyCount).contains(ids.count) else { throw .malformed }
        let keyIDs = ids.compactMap { $0 }
        guard keyIDs.count == ids.count else { throw .malformed }

        // Re-encoding rejects every other spelling of the same bytes, such as line breaks or stray bits.
        let encoded = String(parts[2])
        guard let box = Data(base64Encoded: encoded), box.base64EncodedString() == encoded,
            box.count == Self.boxLength(keyCount: keyIDs.count)
        else { throw .malformed }

        self.init(keyIDs: keyIDs, box: box)
    }

    /// The box for this many keys: the nonce, their bytes and the tag.
    static func boxLength(keyCount: Int) -> Int {
        SealedFormat.nonceLength + keyCount * keyLength + SealedFormat.tagLength
    }

    /// The longest text a copy can have. Longer text is rejected before it's read.
    private static let maximumTextLength: Int = {
        let ids = maximumKeyCount * 2 * KeyID.byteCount + (maximumKeyCount - 1)  // and a `+` between each two
        let box = 4 * ((boxLength(keyCount: maximumKeyCount) + 2) / 3)  // in base64
        return version.utf8.count + 1 + ids + 1 + box
    }()

    /// Whether `part` names some version of the format: `hqr` and a number without leading zeros.
    private static func isVersion(_ part: Substring) -> Bool {
        guard part.hasPrefix("hqr") else { return false }
        let number = part.dropFirst(3).utf8
        guard let first = number.first, first != UInt8(ascii: "0"), number.count <= 9 else { return false }
        return number.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }
}

/// Why a locked copy of the keys couldn't be read, opened or made.
///
/// The descriptions never include keys or codes, so they're safe to log (CLAUDE.md rule 6).
public enum LockedKeysError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The text isn't a locked copy of keys, or the keys inside don't have the IDs it lists.
    case malformed
    /// A newer version of Atrium locked it, in a format this version can't read.
    case unsupportedVersion(String)
    /// The code doesn't open it: it's a different code, or the copy was changed.
    case wrongCode
    /// A copy holds 1 to 16 keys, not this many.
    case invalidKeyCount(Int)
    /// The system's encryption failed. It shouldn't happen.
    case encryptionFailed

    public var description: String {
        switch self {
        case .malformed: "the text isn't a locked copy of keys"
        case .unsupportedVersion(let version): "locked in format \(version), which this version of Atrium can't read"
        case .wrongCode: "the recovery code doesn't open this copy"
        case .invalidKeyCount(let count):
            "a locked copy holds 1 to \(LockedKeys.maximumKeyCount) keys, not \(count)"
        case .encryptionFailed: "the system's encryption failed"
        }
    }
}

#if canImport(CryptoKit)
extension LockedKeys {
    /// Locks `keys` with `code`. The first key is the one that seals new values.
    ///
    /// Locking the same keys twice gives different text, because each lock uses a new random nonce.
    ///
    /// - Throws: `LockedKeysError.invalidKeyCount` unless there are 1 to 16 keys.
    public static func lock(_ keys: [ContentKey], with code: RecoveryCode) throws(LockedKeysError) -> LockedKeys {
        try lock(keys, with: code, nonce: AES.GCM.Nonce())
    }

    /// Locks with a given nonce. Only tests choose the nonce, to compare with known answers.
    static func lock(
        _ keys: [ContentKey],
        with code: RecoveryCode,
        nonce: AES.GCM.Nonce
    ) throws(LockedKeysError) -> LockedKeys {
        guard (1...maximumKeyCount).contains(keys.count) else { throw .invalidKeyCount(keys.count) }
        let keyIDs = keys.map(\.id)
        let plaintext = keys.reduce(into: Data()) { $0.append($1.rawRepresentation) }
        let combined: Data?
        do {
            combined = try AES.GCM.seal(
                plaintext, using: code.recoveryKey, nonce: nonce, authenticating: Data(header(for: keyIDs).utf8)
            ).combined
        } catch {
            throw .encryptionFailed
        }
        // `combined` is `nil` only for nonces that aren't 12 bytes long, which `AES.GCM.Nonce` never makes.
        guard let combined else { throw .encryptionFailed }
        return LockedKeys(keyIDs: keyIDs, box: combined)
    }

    /// The keys inside, in order: the key that seals new values first.
    ///
    /// - Throws: `LockedKeysError.wrongCode` if `code` doesn't open the copy, and `.malformed` if the keys
    ///   inside don't have the IDs it lists.
    public func unlock(with code: RecoveryCode) throws(LockedKeysError) -> [ContentKey] {
        guard let sealedBox = try? AES.GCM.SealedBox(combined: box) else { throw .malformed }
        guard
            let plaintext = try? AES.GCM.open(
                sealedBox, using: code.recoveryKey, authenticating: Data(Self.header(for: keyIDs).utf8))
        else { throw .wrongCode }

        // The box's length was checked, so the plaintext holds 32 bytes for each ID.
        var keys: [ContentKey] = []
        for offset in stride(from: 0, to: plaintext.count, by: Self.keyLength) {
            let start = plaintext.startIndex + offset
            guard let key = try? ContentKey(rawRepresentation: plaintext[start..<start + Self.keyLength]) else {
                throw .malformed
            }
            keys.append(key)
        }
        guard keys.map(\.id) == keyIDs else { throw .malformed }
        return keys
    }
}

extension RecoveryCode {
    /// The key that locks and unlocks the copy of the content keys: 32 bytes of HKDF-SHA256 of the code's
    /// 28 characters, with no salt and the info `HQ recovery code v1`.
    ///
    /// The code is random, so a slow password hash would add nothing: nobody can guess 130 random bits.
    var recoveryKey: SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(characters.utf8)),
            info: Data("HQ recovery code v1".utf8),
            outputByteCount: 32
        )
    }
}
#endif
