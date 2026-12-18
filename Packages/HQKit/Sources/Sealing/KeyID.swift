/// The short, public name of a content key: 8 lowercase hex digits.
///
/// Every sealed value records the ID of the key that sealed it, so a device can tell which key opens it.
/// The ID is derived from the key, so every device computes the same one, and it reveals nothing useful
/// about the key.
public struct KeyID: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    /// How many bytes an ID holds. It's written as twice as many hex digits.
    static let byteCount = 4

    /// The 8 hex digits.
    public let rawValue: String

    /// Reads an ID from its 8 lowercase hex digits, or returns `nil` for anything else.
    public init?(rawValue: String) {
        guard rawValue.utf8.count == 2 * Self.byteCount, rawValue.utf8.allSatisfy(Self.isLowercaseHexDigit) else {
            return nil
        }
        self.rawValue = rawValue
    }

    /// The ID written as these bytes, in order.
    init(bytes: [UInt8]) {
        precondition(bytes.count == Self.byteCount, "A key ID is \(Self.byteCount) bytes")
        let digits = bytes.flatMap { [Self.hexDigits[Int($0 >> 4)], Self.hexDigits[Int($0 & 0x0F)]] }
        rawValue = String(decoding: digits, as: UTF8.self)
    }

    public var description: String { rawValue }

    private static let hexDigits = Array("0123456789abcdef".utf8)

    private static func isLowercaseHexDigit(_ byte: UInt8) -> Bool {
        hexDigits.contains(byte)
    }
}
