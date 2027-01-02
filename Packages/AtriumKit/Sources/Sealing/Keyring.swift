// CryptoKit exists only on Apple platforms. The rest of this target is portable and also builds on
// Linux, in the Docker test lane (ADR 0014).
#if canImport(CryptoKit)
import CryptoKit
import Foundation

/// The keys a device holds: the current one, which seals new values and signs changes, and older ones, which
/// only open values and check signatures made before the key changed.
public struct Keyring: Sendable {
    /// The key that seals new values and signs changes.
    public let current: ContentKey
    /// Every key, the current one first.
    package let all: [ContentKey]
    /// The same, by ID. Two keys share an ID only by chance, about once in 4 billion pairs, so a value or a
    /// signature is tried with each key that has its ID.
    private let keysByID: [KeyID: [ContentKey]]

    public init(current: ContentKey, previous: [ContentKey] = []) {
        self.current = current
        all = [current] + previous
        keysByID = Dictionary(grouping: all, by: \.id)
    }

    /// What decides whether this device can open a value or check a signature: the IDs of its keys, and the formats this
    /// version of Atrium reads.
    package var reads: [String] {
        keysByID.keys.map(\.rawValue).sorted() + [SealedFormat.version, FieldSignature.version]
    }

    /// The keys with this ID. There's more than one only by chance.
    package func keys(withID id: KeyID) -> [ContentKey] {
        keysByID[id] ?? []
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

    /// Signs `change` with the current key. Signing the same change twice gives the same text.
    public func sign(_ change: SignedChange) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: change.bytes(keyID: current.id), using: current.signingKey)
        return FieldSignature(keyID: current.id, code: Data(code)).text
    }

    /// Whether the owner signed exactly this change.
    public func check(_ signatureText: String, of change: SignedChange) -> SignatureCheck {
        guard let signature = FieldSignature(parsing: signatureText) else {
            return FieldSignature.isNewer(signatureText) ? .cannotTellYet : .notSignedByOwner
        }
        guard let keys = keysByID[signature.keyID] else { return .cannotTellYet }
        let bytes = change.bytes(keyID: signature.keyID)
        // CryptoKit compares the codes in constant time.
        let isSigned = keys.contains {
            HMAC<SHA256>.isValidAuthenticationCode(signature.code, authenticating: bytes, using: $0.signingKey)
        }
        return isSigned ? .signedByOwner : .notSignedByOwner
    }

    /// 32 bytes that every device with the current key works out alike from the same text, and that nobody can without it.
    ///
    /// Devices that are apart use them to make the same thing in the same way, such as the day of something that repeats. Each
    /// use starts its text with a name of its own.
    public func sharedCode(for text: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: current.sharedCodeKey))
    }

    /// The key that a signature says it's from, or `nil` if this version of Atrium can't read it.
    package static func signer(of signatureText: String) -> KeyID? {
        FieldSignature(parsing: signatureText)?.keyID
    }
}
#endif
