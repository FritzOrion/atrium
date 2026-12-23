import Foundation
import GRDB
import Sealing

/// The SQL functions that seal and open synced values (ADR 0017). `AtriumDatabase` adds them to every
/// connection, and the triggers that keep each sealed table in step with its plaintext table call them.
///
/// Each takes the value, then the field's table, column and row ID:
/// - `atrium_seal(value, table, column, id)` seals any value, NULL included, as text. It fails without a key,
///   so a write never stores an unsealed value.
/// - `atrium_open(sealed, table, column, id)` gives back the sealed value, or NULL if it can't be opened. A
///   NULL sealed value opens to NULL.
/// - `atrium_opens(sealed, table, column, id)` is 1 if the sealed value is NULL or opens, and 0 if not, which
///   tells a NULL inside apart from a value that can't be opened.
/// - `atrium_opens(sealed, table, column, id, accepts)` also checks what's inside. It's 1 if the sealed value is
///   NULL, or opens to a value whose storage class is in `accepts`, and 0 if not. `accepts` lists the
///   classes the way `typeof()` names them, separated by spaces, such as `'text null'`.
///
/// Opening never fails a statement, so a value that can't be opened never fails a sync. The triggers set
/// such rows aside instead.
enum SealingFunctions {
    static func install(in db: Database, keys: SealingKeys) {
        db.add(
            function: DatabaseFunction("atrium_seal", argumentCount: 4, pure: false) { arguments in
                let address = try address(from: arguments)
                guard let keyring = keys.keyring else { throw KeyUnavailableError() }
                return try keyring.seal(PlainValue(arguments[0]), at: address)
            }
        )
        db.add(
            function: DatabaseFunction("atrium_open", argumentCount: 4, pure: false) { arguments in
                open(arguments, keys: keys)?.databaseValue
            }
        )
        db.add(
            function: DatabaseFunction("atrium_opens", argumentCount: 4, pure: false) { arguments in
                open(arguments, keys: keys) != nil
            }
        )
        db.add(
            function: DatabaseFunction("atrium_opens", argumentCount: 5, pure: false) { arguments in
                if arguments[0].isNull { return true }
                guard let value = open(arguments, keys: keys),
                    case .string(let accepts) = arguments[4].storage
                else { return false }
                return accepts.split(separator: " ").contains { $0 == value.storageClass }
            }
        )
    }

    /// The value sealed in the first argument, or `nil` if it can't be opened.
    private static func open(_ arguments: [DatabaseValue], keys: SealingKeys) -> PlainValue? {
        if arguments[0].isNull { return .null }
        guard case .string(let sealed) = arguments[0].storage,
            let keyring = keys.keyring,
            let address = try? address(from: arguments)
        else { return nil }
        return try? keyring.open(sealed, at: address)
    }

    /// The field that the table, column and row ID arguments name.
    private static func address(from arguments: [DatabaseValue]) throws -> FieldAddress {
        guard case .string(let table) = arguments[1].storage,
            case .string(let column) = arguments[2].storage,
            case .string(let id) = arguments[3].storage,
            let row = UUID(uuidString: id)
        else {
            throw DatabaseError(message: "A sealed field's table, column and row ID must be text, and the ID a UUID")
        }
        return try FieldAddress(table: table, column: column, row: row)
    }
}

extension PlainValue {
    /// The value in a database value, with the same storage class.
    init(_ value: DatabaseValue) {
        switch value.storage {
        case .null: self = .null
        case .int64(let integer): self = .integer(integer)
        case .double(let real): self = .real(real)
        case .string(let text): self = .text(text)
        case .blob(let blob): self = .blob(blob)
        }
    }

    /// The value as a database value, with the same storage class.
    var databaseValue: DatabaseValue {
        switch self {
        case .null: .null
        case .integer(let integer): integer.databaseValue
        case .real(let real): real.databaseValue
        case .text(let text): text.databaseValue
        case .blob(let blob): blob.databaseValue
        }
    }

    /// The value's storage class, named as SQLite's `typeof()` names it.
    var storageClass: String {
        switch self {
        case .null: "null"
        case .integer: "integer"
        case .real: "real"
        case .text: "text"
        case .blob: "blob"
        }
    }
}
