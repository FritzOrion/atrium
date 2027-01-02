import Foundation
import Persistence
import Sealing

/// A text that the service kept because it lost to an edit, or to an erase, whose author hadn't seen it.
struct KeptText: Hashable, Sendable {
    /// The item it was written in, which may have been erased since.
    let item: SyncedItem
    /// The owner's word for the item, such as "note".
    let itemWord: String
    /// The owner's words for this text, such as "Note title".
    let label: String
    let writtenAt: Date
    let text: String
    /// What the service calls it. No two have the same.
    let key: KeptKey
}

/// A kept text with what its item holds now.
struct KeptEntry: Hashable, Identifiable, Sendable {
    let text: KeptText
    let item: ItemNow

    var id: KeptKey { text.key }

    /// Whether the item holds the same text, so that nothing was lost. Two devices may have written the same.
    var isStillThere: Bool {
        if case .here(let now, _, _) = item.state { now == text.text } else { false }
    }
}

/// What the service calls a kept value.
public struct KeptKey: Hashable, Codable, Sendable {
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

    public init(from decoder: any Decoder) throws {
        let kept = try decoder.container(keyedBy: CodingKeys.self)
        address = try ItemAddress(from: decoder)
        column = try kept.decode(String.self, forKey: .column)
        time = try kept.decode(String.self, forKey: .time)
    }

    public func encode(to encoder: any Encoder) throws {
        try address.encode(to: encoder)
        var kept = encoder.container(keyedBy: CodingKeys.self)
        try kept.encode(column, forKey: .column)
        try kept.encode(time, forKey: .time)
    }

    /// `keys` as `SyncState.seenKept` holds them.
    static func text(for keys: Set<KeptKey>) -> String {
        (try? JSONEncoder().encode(keys)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func set(from text: String) -> Set<KeptKey> {
        (try? JSONDecoder().decode(Set<KeptKey>.self, from: Data(text.utf8))) ?? []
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
    /// The text in a kept value, or `nil` if it isn't one to show: the owner didn't sign it, Atrium wrote it by itself, it
    /// doesn't open as text, there's nothing to read in it, or this Atrium doesn't know its field. The service also keeps
    /// references, flags, dates and colors, which are no loss.
    init?(_ kept: KeptPage.Value, tables: [SyncedTable], keyring: Keyring) {
        guard let table = tables.first(where: { $0.sealedName == kept.address.table }),
            let label = table.label(for: kept.field.column),
            kept.field.time.date != SealedMirror.workedOutDate,
            let field = try? kept.address.field(kept.field.column), let value = kept.field.value,
            keyring.check(
                kept.field.signature, of: SignedChange(editOf: field, time: kept.field.time, value: value)
            ) == .signedByOwner,
            case .text(let text)? = try? keyring.open(value, at: field), !text.allSatisfy(\.isWhitespace)
        else { return nil }
        self.init(
            item: SyncedItem(table.name, kept.address.id), itemWord: table.item, label: label,
            writtenAt: kept.field.time.date, text: text,
            key: KeptKey(address: kept.address, column: field.column, time: kept.field.time.text))
    }
}
