import Foundation

/// The field a sealed value belongs to: one column of one row in a synced table.
///
/// Sealing binds a value to its address, so it opens only there. A value copied into another field or
/// row doesn't open (ADR 0017).
public struct FieldAddress: Hashable, Sendable {
    /// The sealed table's name, such as `sealedNotes`, which the sync service sees too.
    public let table: String
    /// The column's name, which the sync service sees too.
    public let column: String
    /// The row's ID.
    public let row: UUID

    /// - Throws: `SealingError.invalidName` if `table` or `column` isn't a plain name: ASCII letters,
    ///   digits and underscores, not starting with a digit.
    public init(table: String, column: String, row: UUID) throws(SealingError) {
        guard Self.isPlainName(table) else { throw .invalidName(table) }
        guard Self.isPlainName(column) else { throw .invalidName(column) }
        self.table = table
        self.column = column
        self.row = row
    }

    /// Whether `name` is ASCII letters, digits and underscores, and doesn't start with a digit.
    ///
    /// Such a name can't contain the zero byte that separates the parts of a value's additional data, so
    /// two different addresses never produce the same bytes. It also needs no escaping in SQL, so the
    /// triggers Atrium generates for synced tables use the same rule.
    public static func isPlainName(_ name: String) -> Bool {
        guard let first = name.utf8.first, !isDigit(first) else { return false }
        return name.utf8.allSatisfy { isDigit($0) || isLetter($0) || $0 == UInt8(ascii: "_") }
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }
}
