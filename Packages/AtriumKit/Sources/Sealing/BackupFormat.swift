import Foundation

// CryptoKit exists only on Apple platforms, so sealing and opening chunks do too. The header is portable.
#if canImport(CryptoKit)
import CryptoKit
#endif

/// The start of a backup file, `ab1`: a few lines that anyone can read. The format is in
/// `docs/privacy/encryption-format.md` ("Backups"). Its body is sealed in chunks (`BackupSealer`, `BackupOpener`).
///
/// The locked copies of the keys are here, outside the seal, because someone with only the file and a recovery code
/// needs one to get a key. Any key of the device that wrote the file opens it, so a code does if it opens one of those keys.
package struct BackupHeader: Equatable, Sendable {
    /// The first part of every backup.
    static let version = "ab1"
    /// The most bytes a header has. A reader needs no more of the file than this to read it.
    package static let maximumLength = 131_072
    /// The most keys and the most locked copies a header has. A locked copy holds as many keys, and the owner rarely has more
    /// than one code.
    static let mostOfEach = 16
    static let saltLength = 32

    /// Random bytes, new for each backup, so that no two seal their body's key in the same way.
    let salt: Data
    let sealedKeys: [SealedKey]
    /// None if there was no recovery code yet.
    package let lockedCopies: [LockedCopy]

    /// The body's key, sealed with one of the owner's keys.
    struct SealedKey: Equatable, Sendable {
        /// The key's 32 bytes, then the tag.
        static let length = 48

        /// The key that opens it.
        let keyID: KeyID
        let box: Data
    }

    /// A locked copy of the keys, as it syncs.
    package struct LockedCopy: Equatable, Sendable {
        /// Its text (`LockedKeys`). A newer Atrium may have written it, so only unlocking it reads what it says.
        package let text: String
        /// When its recovery code was made, in milliseconds since 1970.
        package let madeAt: Int64
        /// The names of the copies that it was made to replace, with a space between two.
        package let replaces: String

        /// It's `nil` if anything wouldn't fit on the line.
        package init?(text: String, madeAt: Int64, replaces: String) {
            guard (1...4000).contains(text.utf8.count), text.utf8.allSatisfy({ (0x21...0x7E).contains($0) }),
                (0...9_999_999_999_999).contains(madeAt),
                replaces.wholeMatch(of: /([0-9a-f]{32}( [0-9a-f]{32}){0,99})?/) != nil
            else { return nil }
            self.text = text
            self.madeAt = madeAt
            self.replaces = replaces
        }
    }

    /// Only the first of each are kept, if there are more than a header holds.
    init(salt: Data, sealedKeys: [SealedKey], lockedCopies: [LockedCopy]) {
        self.salt = salt
        self.sealedKeys = Array(sealedKeys.prefix(Self.mostOfEach))
        self.lockedCopies = Array(lockedCopies.prefix(Self.mostOfEach))
    }

    /// The header as it's written. Every chunk of the body authenticates all of it.
    package var bytes: Data {
        let lines =
            ["\(Self.version).\(salt.base64EncodedString())"]
            + sealedKeys.map { "\($0.keyID) \($0.box.base64EncodedString())" } + [""]
            + lockedCopies.map { "\($0.madeAt) \($0.text)" + ($0.replaces.isEmpty ? "" : " \($0.replaces)") } + [""]
        return Data(lines.map { $0 + "\n" }.joined().utf8)
    }

    /// Reads the header that `file` starts with.
    ///
    /// - Parameter file: The first `maximumLength` bytes of a file, or all of a shorter one.
    /// - Throws: `BackupError.notABackup`, `.newerVersion` or `.damaged`.
    package init(startOf file: Data) throws(BackupError) {
        let start = String(decoding: file.prefix(16), as: UTF8.self)
        guard start.hasPrefix(Self.version + ".") else {
            throw start.prefixMatch(of: /ab[1-9][0-9]*\./) == nil ? .notABackup : .newerVersion
        }
        // The first line, the keys, the copies, and the empty line that ends each. What follows stays in one piece.
        let lines = file.split(
            separator: UInt8(ascii: "\n"), maxSplits: 2 * Self.mostOfEach + 3, omittingEmptySubsequences: false
        ).map { String(decoding: $0, as: UTF8.self) }
        guard let salt = Data(base64Encoded: String(lines[0].dropFirst(Self.version.count + 1))),
            salt.count == Self.saltLength
        else { throw .damaged }
        let keyLines = lines.dropFirst().prefix { !$0.isEmpty }
        let sealedKeys = keyLines.compactMap { line -> SealedKey? in
            let parts = line.split(separator: " ")
            guard parts.count == 2, let keyID = KeyID(rawValue: String(parts[0])),
                let box = Data(base64Encoded: String(parts[1])), box.count == SealedKey.length
            else { return nil }
            return SealedKey(keyID: keyID, box: box)
        }
        let copyLines = lines.dropFirst(keyLines.count + 2).prefix { !$0.isEmpty }
        let lockedCopies = copyLines.compactMap { line -> LockedCopy? in
            let parts = line.split(separator: " ", maxSplits: 2)
            guard parts.count >= 2, let madeAt = Int64(parts[0]) else { return nil }
            return LockedCopy(
                text: String(parts[1]), madeAt: madeAt, replaces: parts.count == 3 ? String(parts[2]) : "")
        }
        self.init(salt: salt, sealedKeys: sealedKeys, lockedCopies: lockedCopies)
        // Writing it again rejects every other spelling, and a line that couldn't be read.
        guard !sealedKeys.isEmpty, file.starts(with: bytes) else { throw .damaged }
    }
}

/// Why Atrium couldn't make a backup, or restore one.
///
/// The descriptions never include data, keys or file paths, so they're safe to log (CLAUDE.md rule 6).
public enum BackupError: Error, Equatable, Sendable, CustomStringConvertible {
    /// There's no key on this device yet, so nothing can seal a backup.
    case noKey
    /// The file isn't a backup.
    case notABackup
    /// A newer version of Atrium made the backup, and it holds something this version doesn't know.
    case newerVersion
    /// The backup was changed, damaged or cut off.
    case damaged
    /// No key that opens the backup is on this device. A recovery code can bring one back (`KeyManager.recover(with:from:)`).
    case missingKey
    /// Atrium already holds something, and a backup only restores into an empty one.
    case notEmpty

    public var description: String {
        switch self {
        case .noKey: "there's no key on this device yet to seal a backup with"
        case .notABackup: "the file isn't an Atrium backup"
        case .newerVersion: "a newer version of Atrium made the backup"
        case .damaged: "the backup is damaged or cut off"
        case .missingKey: "no key that opens the backup is on this device"
        case .notEmpty: "a backup can only be restored into an empty Atrium"
        }
    }
}

#if canImport(CryptoKit)
extension BackupHeader.SealedKey {
    /// Every backup's salt gives a content key another key to seal with here, and that seals only this. So the nonce can be 0.
    private static func nonce() throws -> AES.GCM.Nonce { try AES.GCM.Nonce(data: Data(count: 12)) }

    fileprivate init(_ bodyKey: SymmetricKey, sealedWith key: ContentKey, salt: Data) throws {
        let bytes = bodyKey.withUnsafeBytes { Data($0) }
        let box = try AES.GCM.seal(bytes, using: key.backupKey(salt: salt), nonce: Self.nonce())
        self.init(keyID: key.id, box: box.ciphertext + box.tag)
    }

    /// - Returns: `nil` if `key` didn't seal it.
    fileprivate func open(with key: ContentKey, salt: Data) -> SymmetricKey? {
        let tagLength = SealedFormat.tagLength
        guard let nonce = try? Self.nonce(),
            let sealed = try? AES.GCM.SealedBox(
                nonce: nonce, ciphertext: box.dropLast(tagLength), tag: box.suffix(tagLength)),
            let bytes = try? AES.GCM.open(sealed, using: key.backupKey(salt: salt))
        else { return nil }
        return SymmetricKey(data: bytes)
    }
}

extension BackupHeader {
    /// The nonce of the chunk with this number, counting from 0.
    fileprivate static func nonce(_ number: UInt64, isLast: Bool) throws -> AES.GCM.Nonce {
        let count = withUnsafeBytes(of: number.bigEndian) { Data($0) }
        return try AES.GCM.Nonce(data: Data(count: 3) + count + [isLast ? 1 : 0])
    }
}

/// Seals a backup: its header, then its body in chunks. A chunk opens only in its own place, and the last one only as the
/// last, so a file that was cut off doesn't open.
package struct BackupSealer {
    /// How many bytes every chunk but the last holds.
    static let chunkLength = 1_048_576

    /// What the file starts with.
    package let header: Data
    private let key: SymmetricKey
    private var number: UInt64 = 0
    /// What isn't sealed yet. A full chunk stays here until something follows it, because it could be the last.
    private var waiting = Data()

    /// A backup that each of this device's keys opens.
    package init(with keyring: Keyring, lockedCopies: [BackupHeader.LockedCopy]) throws {
        let salt = SymmetricKey(size: .init(bitCount: 8 * BackupHeader.saltLength)).withUnsafeBytes { Data($0) }
        try self.init(keyring, lockedCopies, salt: salt, bodyKey: SymmetricKey(size: .bits256))
    }

    /// Only tests choose the salt and the body's key, to compare with known answers.
    init(_ keyring: Keyring, _ lockedCopies: [BackupHeader.LockedCopy], salt: Data, bodyKey: SymmetricKey) throws {
        let sealedKeys = try keyring.all.map { try BackupHeader.SealedKey(bodyKey, sealedWith: $0, salt: salt) }
        header = BackupHeader(salt: salt, sealedKeys: sealedKeys, lockedCopies: lockedCopies).bytes
        key = bodyKey
    }

    /// Adds `more` to the body, and gives the chunks that are now ready to write, if any.
    package mutating func seal(_ more: Data) throws -> Data {
        waiting.append(more)
        var chunks = Data()
        while waiting.count > Self.chunkLength {
            chunks.append(try sealChunk(waiting.prefix(Self.chunkLength), isLast: false))
            waiting = Data(waiting.dropFirst(Self.chunkLength))
        }
        return chunks
    }

    /// Seals what's left as the last chunk. The body holds at least one byte by now, because an empty DEFLATE stream has
    /// two.
    package mutating func finish() throws -> Data {
        try sealChunk(waiting, isLast: true)
    }

    private mutating func sealChunk(_ chunk: Data, isLast: Bool) throws -> Data {
        let nonce = try BackupHeader.nonce(number, isLast: isLast)
        let box = try AES.GCM.seal(chunk, using: key, nonce: nonce, authenticating: header)
        number += 1
        return box.ciphertext + box.tag
    }
}

/// Opens the body of a backup, chunk by chunk, in order.
package struct BackupOpener {
    /// How many bytes every sealed chunk but the last has.
    package static let chunkLength = BackupSealer.chunkLength + SealedFormat.tagLength

    private let header: Data
    private let key: SymmetricKey
    private var number: UInt64 = 0

    /// - Throws: `BackupError.missingKey` if `keyring` has none of the keys that open the backup, and `.damaged` if one that it
    ///   has doesn't.
    package init(_ header: BackupHeader, keyring: Keyring?) throws(BackupError) {
        let here = header.sealedKeys.flatMap { sealed in
            (keyring?.keys(withID: sealed.keyID) ?? []).map { (sealed, $0) }
        }
        guard !here.isEmpty else { throw .missingKey }
        guard let key = here.lazy.compactMap({ $0.open(with: $1, salt: header.salt) }).first else { throw .damaged }
        self.header = header.bytes
        self.key = key
    }

    /// Opens the next `chunkLength` bytes of the body, or what's left if they're the last.
    ///
    /// - Throws: `BackupError.damaged` if they aren't what was sealed in this place.
    package mutating func open(_ chunk: Data, isLast: Bool) throws(BackupError) -> Data {
        guard let nonce = try? BackupHeader.nonce(number, isLast: isLast),
            let box = try? AES.GCM.SealedBox(
                nonce: nonce, ciphertext: chunk.dropLast(SealedFormat.tagLength),
                tag: chunk.suffix(SealedFormat.tagLength)),
            let plaintext = try? AES.GCM.open(box, using: key, authenticating: header)
        else { throw .damaged }
        number += 1
        return plaintext
    }
}
#endif
