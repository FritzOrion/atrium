import CryptoKit
import Foundation
import GRDB
import Sealing

/// A locked copy of the content keys, which one recovery code opens (ADR 0018).
///
/// It's locked already, so it travels as it is, without being sealed again. The sync service holds the owner's copies too, and
/// `KeyCopies` says what becomes of each. Those on this device are always the owner's: they were made here, or opened with the
/// owner's code, or signed with one of their keys.
public struct KeyBackup: Equatable, Sendable {
    /// The locked copy's text (`LockedKeys`).
    public let text: String
    /// When the recovery code that locked it was made, in milliseconds since 1970. Devices sign this number, so it's whole, and
    /// no longer than an edit time holds. It tells the owner how old a code is, and how old its keys are at least. A clock can be
    /// wrong, so it never decides which copy counts.
    let milliseconds: Int
    /// The copies that the owner made this code to replace, by their `id`: every one that its device could check, and all that
    /// those had replaced.
    let replaces: Set<String>

    /// The service takes no longer list. The owner would have to make a hundred codes. With more, some are left out.
    static let mostReplaces = 100

    /// When the recovery code that locked it was made.
    public var madeAt: Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    /// What other copies call this one: the start of its text's SHA-256.
    var id: String {
        String(SHA256.hash(data: Data(text.utf8)).hex.prefix(32))
    }

    init(text: String, milliseconds: Int, replaces: Set<String> = []) {
        self.text = text
        self.milliseconds = min(max(milliseconds, 0), 9_999_999_999_999)
        self.replaces =
            replaces.count <= Self.mostReplaces ? replaces : Set(replaces.sorted().prefix(Self.mostReplaces))
    }

    /// - Parameter madeAt: It's rounded to the millisecond. The database holds a fraction from before copies were signed.
    init(text: String, madeAt: Date, replaces: Set<String> = []) {
        let milliseconds = (madeAt.timeIntervalSince1970 * 1000).rounded()
        self.init(text: text, milliseconds: Int(min(max(milliseconds, 0), 9_999_999_999_999)), replaces: replaces)
    }

    /// A new copy.
    ///
    /// - Parameter copies: The owner's copies that this device knows. It replaces them, and everything that they had replaced,
    ///   because a device that was offline all along may still have one of those.
    init(_ lockedKeys: LockedKeys, madeAt: Date, replacing copies: [KeyBackup]) {
        let known = copies.map(\.id)
        let before = Set(copies.flatMap(\.replaces)).subtracting(known).sorted()
        self.init(
            text: lockedKeys.text, madeAt: madeAt, replaces: Set((known + before).prefix(Self.mostReplaces)))
    }

    /// The locked copy, read from its text. Reading fails for a copy from a newer Atrium, or a damaged one.
    public var lockedKeys: Result<LockedKeys, LockedKeysError> {
        Result { () throws(LockedKeysError) in try LockedKeys(parsing: text) }
    }
}

/// The later one is greater, and their texts decide between two from the same millisecond.
extension KeyBackup: Comparable {
    public static func < (lhs: KeyBackup, rhs: KeyBackup) -> Bool {
        (lhs.milliseconds, lhs.text) < (rhs.milliseconds, rhs.text)
    }
}

// MARK: - Signing

extension KeyBackup {
    /// The field that a signature of a copy names, and that a refused one is counted under. It's the same for every copy.
    static let table = "keyBackup"
    static let column = "lockedKeys"
    static let address: ItemAddress = {
        guard let id = UUID(uuidString: "00000000-0000-4000-8000-00000000b0c0") else {
            preconditionFailure("The row of `keyBackup` has no UUID")
        }
        return ItemAddress(table: table, id: id)
    }()

    /// The time that a signature covers, and that a refused copy is counted under.
    var time: EditTime {
        EditTime(milliseconds: milliseconds)
    }

    /// `replaces`, as it's signed, sent and saved.
    var replacesText: String {
        replaces.sorted().joined(separator: " ")
    }

    /// - Returns: `nil` if this isn't what a device wrote.
    static func replaces(from text: String) -> Set<String>? {
        let ids = text.split(separator: " ")
        guard ids.allSatisfy({ $0.wholeMatch(of: /[0-9a-f]{32}/) != nil }) else { return nil }
        return Set(ids.map(String.init))
    }

    /// What a device signs before this copy goes to the sync service: an edit of one field, made when the code was
    /// (`docs/privacy/encryption-format.md`, "Signing the locked copy"). The list comes first, on a line of its own.
    func signedChange() throws(SealingError) -> SignedChange {
        try SignedChange(editOf: Self.address.field(Self.column), time: time, value: "\(replacesText)\n\(text)")
    }
}
