import Foundation
import Persistence
import Sealing

/// A text that the service kept because it lost to an edit, or to an erase, whose author hadn't seen it.
public struct KeptText: Hashable, Sendable {
    /// The item it was written in, which may have been erased since.
    public let item: SyncedItem
    public let column: String
    public let writtenAt: Date
    public let text: String
    let key: KeptKey
}

/// What the service calls a kept value.
struct KeptKey: Hashable, Codable {
    let address: ItemAddress
    let column: String
    let time: String

    private enum CodingKeys: CodingKey {
        case column, time
    }

    init(address: ItemAddress, column: String, time: String) {
        self.address = address
        self.column = column
        self.time = time
    }

    init(from decoder: any Decoder) throws {
        let kept = try decoder.container(keyedBy: CodingKeys.self)
        address = try ItemAddress(from: decoder)
        column = try kept.decode(String.self, forKey: .column)
        time = try kept.decode(String.self, forKey: .time)
    }

    func encode(to encoder: any Encoder) throws {
        try address.encode(to: encoder)
        var kept = encoder.container(keyedBy: CodingKeys.self)
        try kept.encode(column, forKey: .column)
        try kept.encode(time, forKey: .time)
    }
}

/// A request to `/v1/kept`: a page of what's kept, or one value to remove.
enum KeptRequest: Encodable {
    case page(since: KeptKey?)
    case remove(KeptKey)

    private enum CodingKeys: CodingKey {
        case since, remove
    }

    func encode(to encoder: any Encoder) throws {
        var request = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .page(let since): try request.encode(since, forKey: .since)
        case .remove(let key): try request.encode([key], forKey: .remove)
        }
    }
}

/// The answer to `KeptRequest.page`.
struct KeptPage: Decodable {
    let kept: [Value]
    let cursor: KeptKey?
    let more: Bool

    struct Value: Decodable {
        let address: ItemAddress
        let field: ServiceItem.Field

        init(from decoder: any Decoder) throws {
            address = try ItemAddress(from: decoder)
            field = try ServiceItem.Field(from: decoder)
        }
    }
}

extension KeptText {
    /// The text in a kept value, or `nil` if it isn't one to show: the owner didn't sign it, it doesn't open as text, or
    /// this Atrium doesn't know its field. The service also keeps references, flags and dates, which are no loss.
    init?(_ kept: KeptPage.Value, tables: [SyncedTable], keyring: Keyring) {
        guard let table = tables.first(where: { $0.sealedName == kept.address.table }),
            table.sealedColumns.contains(kept.field.column), kept.field.column != SyncedTable.deletedAt,
            let field = try? kept.address.field(kept.field.column), let value = kept.field.value,
            keyring.check(
                kept.field.signature, of: SignedChange(editOf: field, time: kept.field.time, value: value)
            ) == .signedByOwner,
            case .text(let text)? = try? keyring.open(value, at: field)
        else { return nil }
        self.init(
            item: SyncedItem(table.name, kept.address.id), column: field.column, writtenAt: kept.field.time.date,
            text: text, key: KeptKey(address: kept.address, column: field.column, time: kept.field.time.text))
    }
}
