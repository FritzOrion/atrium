import Foundation
import Persistence
import Sealing

/// Made-up states of the encryption screens, for screenshots, previews and snapshot tests
/// (`-AtriumEncryption <state>`).
public enum EncryptionDemo: String, CaseIterable, Sendable {
    /// Set up, with a recovery code.
    case ready
    /// "Have you used Atrium on another device?"
    case setup
    /// The first device's new recovery code.
    case code
    /// Checking the new code.
    case check
    /// Waiting for the key from another device.
    case waiting
    /// Typing the recovery code.
    case recover
    /// Looking around while the key hasn't arrived, so Today shows a notice.
    case banner
    /// Setup stopped before the code was checked, so Today asks to finish it.
    case finish
    /// This build can't use iCloud Keychain.
    case unavailable

    /// The demo a `-AtriumEncryption` launch argument asks for, or `nil` without one. A value Atrium doesn't know shows
    /// `ready`, so a mistyped argument never reaches the owner's keychain or database.
    public init?(launchValue: String?) {
        guard let launchValue else { return nil }
        self = EncryptionDemo(rawValue: launchValue.lowercased()) ?? .ready
    }

    /// The made-up code every demo shows.
    static let sampleCode = (try? RecoveryCode(typed: "7KQ4-M2XD-9PHF-W3RT-6YBN-C8JV-4TYP")) ?? .generate()
    /// The groups the demo's check asks for: 3 and 6.
    static let sampleGroups = [2, 5]
    /// When the demo's key and code were made.
    static let sampleDate = Date(timeIntervalSince1970: 1_804_075_200)  // 2027-03-03 12:00 UTC
}

extension EncryptionModel {
    /// The app's model: the keys of `database`, from iCloud Keychain.
    ///
    /// - Parameter keyCopies: The sync service's locked copy of the keys, or `nil` in a build that has no service.
    public static func live(database: SharedDatabase, keyCopies: KeyCopyService?) -> EncryptionModel {
        EncryptionModel(
            open: { try await keyManager(for: database, store: KeychainKeyStore()) },
            memory: .stored(in: .standard),
            ownerCheck: DeviceOwnerCheck(),
            keyCopies: keyCopies
        )
    }

    /// A model in a made-up state, for screenshots, previews and snapshot tests. Its key is a made-up one in
    /// memory and its database a throwaway one, so it never touches the keychain or the owner's data. It
    /// reaches its state the way the owner would, through the model's own steps, once `start()` runs.
    public static func demo(_ demo: EncryptionDemo, ownerCheck: any OwnerCheck = DeviceOwnerCheck()) -> EncryptionModel
    {
        // The key from the format's test vectors, whose ID is 9170e41f. It protects nothing.
        let key = (try? ContentKey(rawRepresentation: Data(0..<32))) ?? .generate()
        let hasKey = [.ready, .finish].contains(demo)
        let store = InMemoryKeyStore(
            hasKey ? [StoredKey(key: key, madeAt: EncryptionDemo.sampleDate)] : [],
            failure: demo == .unavailable ? .unavailable : nil
        )
        let model = EncryptionModel(
            open: {
                let database = SharedDatabase(at: {
                    URL.temporaryDirectory.appending(path: "Atrium-demo-\(UUID().uuidString).sqlite")
                })
                let manager = try await keyManager(for: database, store: store, now: { EncryptionDemo.sampleDate })
                if demo == .ready {
                    try await manager.saveRecoveryCode(EncryptionDemo.sampleCode)
                }
                return manager
            },
            memory: .inMemory([.waiting, .recover, .banner].contains(demo)),
            ownerCheck: ownerCheck,
            makeCode: { EncryptionDemo.sampleCode },
            pickGroups: { EncryptionDemo.sampleGroups }
        )
        model.demoSteps = { model in
            switch demo {
            case .code: try? await model.setUpFirstDevice()
            case .check:
                try? await model.setUpFirstDevice()
                model.codeWrittenDown()
            case .recover: model.showRecovery()
            case .banner: model.hideWaitingScreen()
            case .ready, .setup, .waiting, .finish, .unavailable: break
            }
        }
        return model
    }

    private static func keyManager(
        for database: SharedDatabase, store: any KeyStore, now: @escaping @Sendable () -> Date = { Date() }
    ) async throws -> KeyManager {
        let opened = try await database.open()
        return KeyManager(
            store: store, database: opened.database, keys: opened.keys, mirror: opened.mirror, now: now)
    }
}
