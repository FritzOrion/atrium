import Foundation
import Sealing

/// An item as the sync service names it.
package struct ItemAddress: Hashable, Sendable {
    /// The sealed table, such as `sealedTasks`. From the service, it can be one that only a newer Atrium has.
    package let table: String
    package let id: UUID

    package init(table: String, id: UUID) {
        self.table = table
        self.id = id
    }

    package func field(_ column: String) throws(SealingError) -> FieldAddress {
        try FieldAddress(table: table, column: column, row: id)
    }
}

/// What the sync service holds for one item (`server/sync/README.md`): the last edit of each of its fields, or its erase.
///
/// Reading one checks that every part is spelled as the contract says, so the rest of Atrium can trust these types. It
/// doesn't say whether the owner signed it. `SealedMirror` checks that before it takes one.
package struct ServiceItem: Equatable, Sendable {
    package let address: ItemAddress
    package let content: Content

    package enum Content: Equatable, Sendable {
        case live([Field])
        case erased(Erase)
    }

    /// The last edit of a field. The column can be one that only a newer Atrium has.
    package struct Field: Equatable, Sendable {
        package let column: String
        package let time: EditTime
        /// A sealed value, another item's ID, or `nil` for NULL.
        package let value: String?
        package let signature: String
    }

    package struct Erase: Equatable, Sendable {
        package let time: EditTime
        package let seen: SeenEdits
        package let signature: String
    }
}

/// The edits that the author of an erase had seen.
package struct SeenEdits: Equatable, Sendable {
    /// The exact text the author signed: a JSON object from column to edit time, or to empty text for a value the device
    /// couldn't show.
    package let text: String
    private let times: [String: EditTime]

    /// Reads the text. Anything else gives `nil`.
    package init?(parsing text: String) {
        guard let listed = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { return nil }
        var times: [String: EditTime] = [:]
        for (column, time) in listed where !time.isEmpty {
            guard let time = EditTime(parsing: time) else { return nil }
            times[column] = time
        }
        self.text = text
        self.times = times
    }

    /// The edit of `column` that the author had seen, or `nil` for none.
    package subscript(column: String) -> EditTime? {
        times[column]
    }

    /// Whether the author had seen every edit that `other` lists, or a later one.
    func covers(_ other: SeenEdits) -> Bool {
        other.times.allSatisfy { column, time in times[column].map { time <= $0 } ?? false }
    }
}

// MARK: - Reading a reply

extension ServiceItem: Decodable {
    private enum CodingKeys: CodingKey {
        case table, id, fields, erased
    }

    package init(from decoder: any Decoder) throws {
        let item = try decoder.container(keyedBy: CodingKeys.self)
        address = try ItemAddress(from: decoder)
        switch (item.contains(.fields), item.contains(.erased)) {
        case (true, false):
            let fields = try item.decode([Field].self, forKey: .fields)
            guard !fields.isEmpty, Set(fields.map(\.column)).count == fields.count else {
                throw DecodingError.brokenRule(in: decoder)
            }
            content = .live(fields)
        case (false, true):
            content = .erased(try item.decode(Erase.self, forKey: .erased))
        default:
            throw DecodingError.brokenRule(in: decoder)
        }
    }
}

extension ItemAddress: Codable {
    private enum CodingKeys: CodingKey {
        case table, id
    }

    package init(from decoder: any Decoder) throws {
        let item = try decoder.container(keyedBy: CodingKeys.self)
        table = try item.decode(String.self, forKey: .table)
        let text = try item.decode(String.self, forKey: .id)
        guard FieldAddress.isPlainName(table), let id = UUID(uuidString: text), id.text == text else {
            throw DecodingError.brokenRule(in: decoder)
        }
        self.id = id
    }

    package func encode(to encoder: any Encoder) throws {
        var item = encoder.container(keyedBy: CodingKeys.self)
        try item.encode(table, forKey: .table)
        try item.encode(id.text, forKey: .id)
    }
}

extension ServiceItem.Field: Decodable {
    private enum CodingKeys: CodingKey {
        case column, time, value, signature
    }

    package init(from decoder: any Decoder) throws {
        let field = try decoder.container(keyedBy: CodingKeys.self)
        column = try field.decode(String.self, forKey: .column)
        guard FieldAddress.isPlainName(column) else { throw DecodingError.brokenRule(in: decoder) }
        time = try field.decodeEditTime(forKey: .time)
        value = try field.decode(String?.self, forKey: .value)
        signature = try field.decode(String.self, forKey: .signature)
    }
}

extension ServiceItem.Erase: Decodable {
    private enum CodingKeys: CodingKey {
        case time, seen, signature
    }

    package init(from decoder: any Decoder) throws {
        let erase = try decoder.container(keyedBy: CodingKeys.self)
        time = try erase.decodeEditTime(forKey: .time)
        guard let seen = SeenEdits(parsing: try erase.decode(String.self, forKey: .seen)) else {
            throw DecodingError.brokenRule(in: decoder)
        }
        self.seen = seen
        signature = try erase.decode(String.self, forKey: .signature)
    }
}

extension KeyedDecodingContainer {
    fileprivate func decodeEditTime(forKey key: Key) throws -> EditTime {
        guard let time = EditTime(parsing: try decode(String.self, forKey: key)) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Not an edit time")
        }
        return time
    }
}

extension DecodingError {
    /// A reply that's JSON of the right shape, but breaks a rule of the contract.
    package static func brokenRule(in decoder: any Decoder) -> DecodingError {
        .dataCorrupted(Context(codingPath: decoder.codingPath, debugDescription: "It breaks a rule of the contract"))
    }
}
