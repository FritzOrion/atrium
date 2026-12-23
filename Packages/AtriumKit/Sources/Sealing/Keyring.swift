// CryptoKit exists only on Apple platforms. The rest of this target is portable and also builds on
// Linux, in the Docker test lane (ADR 0014).
#if canImport(CryptoKit)
import CryptoKit
import Foundation

/// The keys a device holds: the current one, which seals new values, and older ones, which only open
/// values sealed before the key changed.
public struct Keyring: Sendable {
    /// The key that seals new values.
    public let current: ContentKey
    /// Every key, by ID. Two keys share an ID only by chance, about once in 4 billion pairs, so a value is
    /// tried with each key that has its ID.
    private let keysByID: [KeyID: [ContentKey]]

    public init(current: ContentKey, previous: [ContentKey] = []) {
        self.current = current
        keysByID = Dictionary(grouping: [current] + previous, by: \.id)
    }

    /// Seals `value` for the field at `address` with the current key.
    ///
    /// Sealing the same value twice gives different text, because each seal uses a new random nonce.
    ///
    /// - Throws: `SealingError.valueTooLarge` if the value is over 512 KiB once encoded.
    public func seal(_ value: PlainValue, at address: FieldAddress) throws(SealingError) -> String {
        try seal(value, at: address, nonce: AES.GCM.Nonce())
    }

    /// Seals with a given nonce. Only tests choose the nonce, to compare with known answers.
    func seal(_ value: PlainValue, at address: FieldAddress, nonce: AES.GCM.Nonce) throws(SealingError) -> String {
        let plaintext = try PlaintextCoding.encode(value)
        let additionalData = SealedFormat.additionalData(keyID: current.id, address: address)
        let combined: Data?
        do {
            combined = try AES.GCM.seal(
                plaintext, using: current.valueKey, nonce: nonce, authenticating: additionalData
            ).combined
        } catch {
            throw .encryptionFailed
        }
        // `combined` is `nil` only for nonces that aren't 12 bytes long, which `AES.GCM.Nonce` never makes.
        guard let combined else { throw .encryptionFailed }
        return Envelope(keyID: current.id, box: combined).text
    }

    /// Opens a value sealed for the field at `address`.
    ///
    /// - Throws: `SealingError.missingKey` if this device doesn't have the value's key,
    ///   `.authenticationFailed` if the value was changed or belongs to another field, and `.malformed`,
    ///   `.unsupportedVersion` or `.invalidPlaintext` if it isn't a value this version of Atrium can read.
    public func open(_ sealed: String, at address: FieldAddress) throws(SealingError) -> PlainValue {
        let envelope = try Envelope(parsing: sealed)
        guard let keys = keysByID[envelope.keyID] else { throw .missingKey(envelope.keyID) }
        guard let box = try? AES.GCM.SealedBox(combined: envelope.box) else { throw .malformed }
        let additionalData = SealedFormat.additionalData(keyID: envelope.keyID, address: address)
        for key in keys {
            if let plaintext = try? AES.GCM.open(box, using: key.valueKey, authenticating: additionalData) {
                return try PlaintextCoding.decode(plaintext)
            }
        }
        throw .authenticationFailed
    }
}
#endif
