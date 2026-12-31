import DesignSystem

extension EncryptionModel {
    /// What Today tells the owner about encryption.
    public enum Notice: String, CaseIterable, Sendable {
        /// The owner chose "Look around meanwhile", and the key hasn't arrived.
        case waitingForKey = "waiting-for-key"
        /// Setup stopped before the recovery code was checked, so there's no code yet.
        case finishRecoveryCode = "finish-recovery-code"
        /// A key reached this device that the recovery code doesn't cover, such as a second key made by mistake.
        case newRecoveryCodeNeeded = "new-recovery-code-needed"
        /// A recovery code opens a key that isn't on this device.
        case keyMissing = "key-missing"
        /// The keychain failed or is locked, so changes can't be saved.
        case keyUnreachable = "key-unreachable"
        /// Atrium's database didn't open.
        case databaseFailed = "database-failed"

        public var title: String {
            switch self {
            case .waitingForKey: "Waiting for your key"
            case .finishRecoveryCode: "Finish your recovery code"
            case .newRecoveryCodeNeeded: "Make a new recovery code"
            case .keyMissing: "One of your keys is missing here"
            case .keyUnreachable: "Atrium can't reach its key"
            case .databaseFailed: "Atrium couldn't open its database"
            }
        }

        public var message: String {
            switch self {
            case .waitingForKey:
                "You can look around. Changes to your data can't be saved until it arrives."
            case .finishRecoveryCode:
                "It gets your data back if you ever lose iCloud Keychain. It takes about a minute."
            case .newRecoveryCodeNeeded:
                "Your data has a second key, and your code doesn't cover it. A new code covers both."
            case .keyMissing:
                "Some of your data can't show without it. If it doesn't arrive soon, your recovery code brings it back."
            case .keyUnreachable:
                "Changes to your data can't be saved until it can."
            case .databaseFailed:
                "Your data stays on this device, but Atrium can't show or save it right now."
            }
        }

        public var actionTitle: String {
            switch self {
            case .waitingForKey: "Details"
            case .finishRecoveryCode: "Finish"
            case .newRecoveryCodeNeeded: "Make one"
            case .keyMissing: "Use my code"
            case .keyUnreachable, .databaseFailed: "Try again"
            }
        }

        public var systemImage: String {
            switch self {
            case .waitingForKey, .keyMissing: "key.horizontal"
            case .finishRecoveryCode, .newRecoveryCodeNeeded: "lock.shield"
            case .keyUnreachable: "key.slash"
            case .databaseFailed: "exclamationmark.triangle"
            }
        }

        public var kind: AtriumStatusKind {
            switch self {
            case .waitingForKey, .finishRecoveryCode, .newRecoveryCodeNeeded, .keyMissing, .keyUnreachable: .warning
            case .databaseFailed: .danger
            }
        }
    }
}
