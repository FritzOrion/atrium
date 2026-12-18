import Foundation

/// Turns a value into the bytes that get encrypted, and back.
///
/// The first byte says which storage class the value has. Numbers follow as 8 big-endian bytes. Everything
/// else is padded: its bytes, then a 0x80 marker, then zeros up to `Padding.paddedLength` (ISO/IEC 7816-4
/// style). Decoding is strict, so each value has exactly one encoding.
enum PlaintextCoding {
    /// The first byte of an encoded value. The numbers are part of the format and never change.
    enum Tag: UInt8 {
        case null = 0
        case integer = 1
        case real = 2
        case text = 3
        case blob = 4
    }

    /// Ends a padded value's bytes. Only zeros follow it.
    static let marker: UInt8 = 0x80

    /// The length of an encoded number: its tag and 8 bytes.
    static let numberLength = 9

    static func encode(_ value: PlainValue) throws(SealingError) -> Data {
        switch value {
        case .null: try padded(.null, [])
        case .integer(let integer): number(.integer, UInt64(bitPattern: integer))
        case .real(let real): number(.real, real.bitPattern)
        case .text(let text): try padded(.text, Array(text.utf8))
        case .blob(let blob): try padded(.blob, Array(blob))
        }
    }

    static func decode(_ data: Data) throws(SealingError) -> PlainValue {
        let bytes = Array(data)
        guard let first = bytes.first, let tag = Tag(rawValue: first) else { throw .invalidPlaintext }
        switch tag {
        case .integer: return .integer(Int64(bitPattern: try numberBits(bytes)))
        case .real: return .real(Double(bitPattern: try numberBits(bytes)))
        case .null:
            guard try paddedPayload(bytes).isEmpty else { throw .invalidPlaintext }
            return .null
        case .text:
            guard let text = String(validating: try paddedPayload(bytes), as: UTF8.self) else {
                throw .invalidPlaintext
            }
            return .text(text)
        case .blob:
            return .blob(Data(try paddedPayload(bytes)))
        }
    }

    // MARK: - Numbers

    private static func number(_ tag: Tag, _ bits: UInt64) -> Data {
        var data = Data([tag.rawValue])
        withUnsafeBytes(of: bits.bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    private static func numberBits(_ bytes: [UInt8]) throws(SealingError) -> UInt64 {
        guard bytes.count == numberLength else { throw .invalidPlaintext }
        return bytes.dropFirst().reduce(0) { $0 << 8 | UInt64($1) }
    }

    // MARK: - Padded values

    private static func padded(_ tag: Tag, _ payload: [UInt8]) throws(SealingError) -> Data {
        let length = 1 + payload.count + 1  // The tag, the payload and the marker.
        // Padding never shrinks a value, so checking before padding also keeps the arithmetic small.
        guard length <= SealedFormat.maximumPlaintextLength else {
            throw .valueTooLarge(byteCount: payload.count)
        }
        let paddedLength = Padding.paddedLength(length)
        var data = Data(capacity: paddedLength)
        data.append(tag.rawValue)
        data.append(contentsOf: payload)
        data.append(marker)
        data.append(contentsOf: repeatElement(0, count: paddedLength - length))
        return data
    }

    /// The bytes between the tag and the marker, after checking that the padding is exactly what `padded`
    /// writes.
    private static func paddedPayload(_ bytes: [UInt8]) throws(SealingError) -> ArraySlice<UInt8> {
        guard let markerIndex = bytes.lastIndex(where: { $0 != 0 }), markerIndex > 0, bytes[markerIndex] == marker,
            bytes.count == Padding.paddedLength(markerIndex + 1)
        else { throw .invalidPlaintext }
        return bytes[1..<markerIndex]
    }
}
