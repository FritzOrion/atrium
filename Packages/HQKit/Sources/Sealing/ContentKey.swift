// CryptoKit exists only on Apple platforms. The rest of this target is portable and also builds on
// Linux, in the Docker test lane (ADR 0014).
#if canImport(CryptoKit)
import CryptoKit
import Foundation

/// The key that seals HQ's synced content: 256 random bits (ADR 0017, "Keys").
///
/// The first device creates it, and iCloud Keychain brings it to the others. Values are never sealed with
/// it directly. Each use gets its own key derived from it with HKDF, so uses added later can't interfere.
public struct ContentKey: Sendable {
    /// The key's public ID, which every value it seals records.
    public let id: KeyID
    /// The AES-256-GCM key for sealed values.
    let valueKey: SymmetricKey

    /// A new random key, from the system's secure random generator.
    public static func generate() -> ContentKey {
        ContentKey(SymmetricKey(size: .bits256))
    }

    /// The key with these 32 bytes.
    ///
    /// - Throws: `SealingError.invalidKey` for any other length.
    public init(rawRepresentation bytes: some ContiguousBytes) throws(SealingError) {
        let key = SymmetricKey(data: bytes)
        guard key.bitCount == 256 else { throw .invalidKey }
        self.init(key)
    }

    private init(_ key: SymmetricKey) {
        let idBytes = Self.derive(from: key, info: "HQ key ID v1", byteCount: KeyID.byteCount)
        id = KeyID(bytes: idBytes.withUnsafeBytes { Array($0) })
        valueKey = Self.derive(from: key, info: "HQ sealed values v1", byteCount: 32)
    }

    /// HKDF-SHA256 with no salt. The key is already uniformly random, so it needs none (RFC 5869, 3.1).
    private static func derive(from key: SymmetricKey, info: String, byteCount: Int) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data(info.utf8), outputByteCount: byteCount)
    }
}
#endif
