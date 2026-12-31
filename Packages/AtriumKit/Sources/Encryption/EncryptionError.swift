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
    /// There's no locked copy on this device to try, and the sync service couldn't be asked for its own.
    case service(KeyCopyProblem)
    /// The code opens no locked copy on this device. The sync service may hold one that it opens, and couldn't be asked.
    case notOpenedHere(KeyCopyProblem)
    /// The sync service couldn't be asked whether another device came first, so Atrium made no key.
    case cantAskIfFirst(KeyCopyProblem)
    /// The code opened a locked copy, but not of the key that's missing on this device.
    case keyStillMissing
    /// Atrium hasn't opened its database yet.
    case notReady
    /// Another step is under way.
    case busy

    /// What to say when no locked copy opened.
    ///
    /// - Parameter problem: Why the sync service's copies couldn't be tried, if they couldn't.
    init(_ error: KeyManagerError, notAsked problem: KeyCopyProblem?) {
        self =
            switch (error, problem) {
            case (.noBackup, let problem?), (.lockedKeys(.malformed), let problem?): .service(problem)
            case (.lockedKeys(.wrongCode), let problem?): .notOpenedHere(problem)
            default: .keys(error)
            }
    }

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
        case .service(.cantConnect):
            "Atrium needs a connection to get the locked copy of your key. Connect this device to the internet, then try "
                + "again."
        case .service(.clockWrong):
            "This device's clock is wrong, so Atrium can't get the locked copy of your key. Set the right time, then try "
                + "again."
        case .service(.signedOut):
            "Sign in to sync on this device first. Then Atrium can get the locked copy of your key."
        case .service(.failed):
            "Atrium couldn't get the locked copy of your key from the sync service. Try again later."
        case .notOpenedHere(let problem):
            "This code doesn't open your key on this device. If you made it on another one, "
                + Self.beforeTryingAgain(problem)
        case .cantAskIfFirst(.cantConnect):
            "Atrium needs a connection to check whether you've used it on another device. Connect this one to the internet, "
                + "then try again."
        case .cantAskIfFirst(.clockWrong):
            "This device's clock is wrong, so Atrium can't check whether you've used it on another device. Set the right "
                + "time, then try again."
        case .cantAskIfFirst(.signedOut):
            "Sign in to sync on this device first. Then Atrium can check whether you've used it on another one."
        case .cantAskIfFirst(.failed):
            "Atrium couldn't check with the sync service whether you've used it on another device. Try again later."
        case .keyStillMissing:
            "This code works, but it doesn't cover the key that's missing here. If you have an older code, try that one."
        case .notReady, .busy:
            "Atrium is still busy. Try again in a moment."
        }
    }

    private static func beforeTryingAgain(_ problem: KeyCopyProblem) -> String {
        switch problem {
        case .cantConnect: "connect to the internet, then try again."
        case .clockWrong: "set the right time here, then try again."
        case .signedOut: "sign in to sync here, then try again."
        case .failed: "try again later, because Atrium couldn't ask the sync service about it."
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
            "The locked copy of your key hasn't reached this device yet. It comes when your devices sync. Try again "
                + "after that."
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
