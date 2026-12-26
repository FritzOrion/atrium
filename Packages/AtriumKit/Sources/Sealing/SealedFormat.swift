import Foundation

/// Version 1 of Atrium's sealed-value format, `hq1`.
///
/// The specification is `docs/privacy/encryption-format.md`. Data already sealed depends on it, so a change
/// to anything here needs a new version, and the specification changes with it.
enum SealedFormat {
    /// The first part of every sealed value.
    static let version = "hq1"

    /// AES-GCM's nonce length.
    static let nonceLength = 12
    /// AES-GCM's tag length.
    static let tagLength = 16

    /// The longest plaintext Atrium seals: 512 KiB once encoded and padded. The sync service's database, D1
    /// (ADR 0024), holds at most 2 MB in one row, so larger values will go to file storage instead.
    static let maximumPlaintextLength = 512 * 1024

    /// The additional authenticated data for a value: the format, the key ID, the table, the column and
    /// the row, joined by zero bytes. It binds the value to its field and key.
    static func additionalData(keyID: KeyID, address: FieldAddress) -> Data {
        let parts = [version, keyID.rawValue, address.table, address.column, address.row.uuidString.lowercased()]
        return Data(parts.joined(separator: "\u{0}").utf8)
    }
}

/// A sealed value as text, the way it's stored and synced: `hq1.<key ID>.<base64 of the AES-GCM box>`.
struct Envelope: Equatable {
    let keyID: KeyID
    /// AES-GCM's combined box: the nonce, then the ciphertext, then the tag.
    let box: Data

    init(keyID: KeyID, box: Data) {
        self.keyID = keyID
        self.box = box
    }

    var text: String {
        "\(SealedFormat.version).\(keyID.rawValue).\(box.base64EncodedString())"
    }

    /// Reads a sealed value's text. Only text that `text` could have produced is accepted.
    init(parsing text: String) throws(SealingError) {
        guard text.utf8.count <= Self.maximumTextLength else { throw .malformed }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts[0] == SealedFormat.version else {
            throw Self.isVersion(parts[0]) ? .unsupportedVersion(String(parts[0])) : .malformed
        }
        guard parts.count == 3, let keyID = KeyID(rawValue: String(parts[1])) else { throw .malformed }

        // Re-encoding rejects every other spelling of the same bytes, such as line breaks or stray bits.
        let encoded = String(parts[2])
        guard let box = Data(base64Encoded: encoded), box.base64EncodedString() == encoded,
            (Self.minimumBoxLength...Self.maximumBoxLength).contains(box.count)
        else { throw .malformed }

        self.init(keyID: keyID, box: box)
    }

    /// A box holds the nonce and the tag, and at least one byte of ciphertext.
    private static let minimumBoxLength = SealedFormat.nonceLength + SealedFormat.tagLength + 1
    private static let maximumBoxLength =
        SealedFormat.nonceLength + SealedFormat.maximumPlaintextLength + SealedFormat.tagLength
    /// `hq1.`, the key ID, `.` and the base64 of the longest box. Longer text is rejected before it's read.
    private static let maximumTextLength =
        SealedFormat.version.utf8.count + 1 + 2 * KeyID.byteCount + 1 + 4 * ((maximumBoxLength + 2) / 3)

    /// Whether `part` names some version of the format: `hq` and a number without leading zeros.
    private static func isVersion(_ part: Substring) -> Bool {
        guard part.hasPrefix("hq") else { return false }
        let number = part.dropFirst(2).utf8
        guard let first = number.first, first != UInt8(ascii: "0"), number.count <= 9 else { return false }
        return number.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }
}
