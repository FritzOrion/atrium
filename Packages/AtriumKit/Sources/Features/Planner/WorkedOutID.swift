import CryptoKit
import Foundation
import Planning
import Sealing

/// IDs that every device works out alike, so two devices that do the same thing while they're apart change one row.
///
/// They never change, or a day that was done would be due again.
enum WorkedOutID {
    /// One day of something that repeats.
    ///
    /// It comes from a seed that the sync service can't open. The service sees the IDs, and can't tell which day one is for, or
    /// of what.
    static func day(_ day: Day, of repeated: UUID, seed: String) -> UUID {
        let text = "Atrium day v1 \(repeated.uuidString.lowercased()) \(day.text)"
        let key = SymmetricKey(data: Data(seed.utf8))
        return uuid(Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)))
    }

    /// What a task becomes when the owner makes it repeat. Without the key, nobody can tell which task it came from.
    static func repeating(from task: UUID, _ keyring: Keyring) -> UUID {
        uuid(keyring.sharedCode(for: "Atrium repeat v1 \(task.uuidString.lowercased())"))
    }

    /// What the IDs of its days come from. It's stored with what repeats, so its days keep their IDs if the owner's key is
    /// ever another one.
    static func seed(for repeated: UUID, _ keyring: Keyring) -> String {
        keyring.sharedCode(for: "Atrium repeat seed v1 \(repeated.uuidString.lowercased())").base64EncodedString()
    }

    private static func uuid(_ code: Data) -> UUID {
        var bytes = Array(code.prefix(16))
        // Version 8 is for IDs that an app makes its own way.
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

/// Makes the IDs of what the owner adds.
enum NewID {
    /// Tests set it, so that a random history can run again.
    @TaskLocal static var make: @Sendable () -> UUID = { UUID() }
}
