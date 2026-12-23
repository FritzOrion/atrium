/// Why a value couldn't be sealed or opened.
///
/// The descriptions never include the value itself, so they're safe to log (CLAUDE.md rule 6).
public enum SealingError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A table or column name that isn't a plain SQL name. This is a bug in Atrium.
    case invalidName(String)
    /// The key isn't 256 bits long.
    case invalidKey
    /// The value is too large to seal. Values this large will be stored as CloudKit assets (ADR 0017).
    case valueTooLarge(byteCount: Int)
    /// The system's encryption failed. It shouldn't happen.
    case encryptionFailed
    /// The text isn't a sealed value.
    case malformed
    /// The value was sealed by a newer version of Atrium, in a format this version can't read.
    case unsupportedVersion(String)
    /// The value was sealed with a key this device doesn't have, or doesn't have yet.
    case missingKey(KeyID)
    /// The value doesn't open with its key: it was changed, damaged or copied from another field.
    case authenticationFailed
    /// The value opened, but what's inside isn't valid. This is a bug in Atrium, or a format Atrium can't read.
    case invalidPlaintext

    public var description: String {
        switch self {
        case .invalidName(let name): "\"\(name)\" isn't a plain table or column name"
        case .invalidKey: "the key isn't 256 bits long"
        case .valueTooLarge(let byteCount): "a value of \(byteCount) bytes is too large to seal"
        case .encryptionFailed: "the system's encryption failed"
        case .malformed: "the text isn't a sealed value"
        case .unsupportedVersion(let version): "sealed in format \(version), which this version of Atrium can't read"
        case .missingKey(let keyID): "sealed with key \(keyID), which isn't on this device"
        case .authenticationFailed: "the value was changed, damaged or copied from another field"
        case .invalidPlaintext: "the value opened, but its contents aren't valid"
        }
    }
}
