import Persistence
import Sealing

/// Why an encryption step didn't work. `message` says it in the owner's words.
public enum EncryptionError: Error, Equatable, Sendable {
    /// What the owner typed isn't a recovery code.
    case notACode(RecoveryCodeError)
    /// These groups, from 0 to 6, don't match the new code.
    case groupsDontMatch([Int])
    /// The keys or their locked copy couldn't be used.
    case keys(KeyManagerError)
    /// Atrium hasn't opened its database yet.
    case notReady
    /// Another step is under way.
    case busy

    /// What went wrong and what to do, for the owner.
    public var message: String {
        switch self {
        case .notACode(.invalidCharacter):
            "Codes never have a U. Check whether it's a V."
        case .notACode(.wrongLength(0)):
            "Type the 28 characters from your paper."
        case .notACode(.wrongLength(let count)):
            "That's \(count) letters and digits. A code has 28."
        case .notACode(.typo):
            "This code has a typo. Check each group against your paper."
        case .groupsDontMatch(let groups):
            Self.mismatch(groups)
        case .keys(let error):
            Self.message(for: error)
        case .notReady, .busy:
            "Atrium is still busy. Try again in a moment."
        }
    }

    private static func mismatch(_ groups: [Int]) -> String {
        let numbers = groups.map { "\($0 + 1)" }
        let named = numbers.count == 1 ? "Group \(numbers[0]) doesn't" : "Groups \(numbers.formatted()) don't"
        return "\(named) match. Check against your paper, or show the code again."
    }

    private static func message(for error: KeyManagerError) -> String {
        switch error {
        case .noBackup:
            "Atrium hasn't found the locked copy of your key in iCloud yet. Check that you're signed in to iCloud, "
                + "then try again."
        case .lockedKeys(.wrongCode):
            "This code doesn't open your key. If you've made a new code since, use that one."
        case .lockedKeys(.unsupportedVersion):
            "A newer version of Atrium locked your key. Update Atrium on this device, then try again."
        case .lockedKeys:
            "The locked copy of your key is damaged, so no code opens it. A device that has your key can make "
                + "a new code."
        case .keyStore(.unavailable):
            "This build of Atrium can't use iCloud Keychain."
        case .keyStore(.locked):
            "The keychain is locked. Unlock this device, then try again."
        case .keyStore(.failed):
            "Atrium couldn't reach iCloud Keychain. Try again."
        case .database:
            "Atrium couldn't use its database. Try again."
        case .noKeys:
            "There's no key on this device to lock yet."
        case .tooManyKeys(let count):
            "This device has \(count) keys, more than one code covers."
        }
    }
}
