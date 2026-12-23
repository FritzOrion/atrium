import Foundation
import Testing

@testable import Sealing

@Suite("Plaintext coding")
struct PlaintextCodingTests {
    static let values: [PlainValue] = [
        .null,
        .integer(0), .integer(1), .integer(-1), .integer(.max), .integer(.min),
        .real(0), .real(3.25), .real(.pi), .real(.infinity), .real(-.infinity), .real(.leastNonzeroMagnitude),
        .real(.greatestFiniteMagnitude),
        .text(""), .text("Hello, HQ"), .text("Café ☕ 👩🏽‍💻"), .text("e\u{301}"), .text("a\u{0}b"),
        .text(String(repeating: "x", count: 62)), .text(String(repeating: "x", count: 63)),
        .text(String(repeating: "y", count: 300)),
        .blob(Data()), .blob(Data([0x80])), .blob(Data([0x01, 0x00, 0x00])), .blob(Data([0x00, 0x80])),
        .blob(Data((0...255).map { UInt8($0) })),
    ]

    @Test("Values come back exactly as they went in", arguments: values)
    func roundTrip(value: PlainValue) throws {
        #expect(try PlaintextCoding.decode(PlaintextCoding.encode(value)) == value)
    }

    @Test(
        "Reals keep their exact bits, including -0 and NaN payloads",
        arguments: [
            (-0.0).bitPattern, Double.nan.bitPattern, (-Double.nan).bitPattern, Double.signalingNaN.bitPattern,
            0x7FF8_0000_0000_1234,
        ]
    )
    func realBits(bits: UInt64) throws {
        let decoded = try PlaintextCoding.decode(PlaintextCoding.encode(.real(Double(bitPattern: bits))))
        guard case .real(let real) = decoded else {
            Issue.record("Decoded \(decoded), not a real")
            return
        }
        #expect(real.bitPattern == bits)
    }

    @Test("Numbers are 9 bytes, and everything else is padded")
    func sizes() throws {
        for value in Self.values {
            let length = try PlaintextCoding.encode(value).count
            switch value {
            case .integer, .real:
                #expect(length == PlaintextCoding.numberLength)
            case .null:
                #expect(length == 64)
            case .text(let text):
                #expect(length == Padding.paddedLength(text.utf8.count + 2))
            case .blob(let blob):
                #expect(length == Padding.paddedLength(blob.count + 2))
            }
        }
    }

    @Test("The bytes match the specification")
    func exactBytes() throws {
        #expect(try PlaintextCoding.encode(.integer(1)) == Data([1, 0, 0, 0, 0, 0, 0, 0, 1]))
        #expect(try PlaintextCoding.encode(.integer(-2)) == Data([1, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE]))
        #expect(try PlaintextCoding.encode(.real(1)) == Data([2, 0x3F, 0xF0, 0, 0, 0, 0, 0, 0]))
        #expect(try PlaintextCoding.encode(.null) == Data([0, 0x80] + zeros(62)))
        #expect(try PlaintextCoding.encode(.text("A")) == Data([3, 0x41, 0x80] + zeros(61)))
        #expect(try PlaintextCoding.encode(.blob(Data([0, 0x80]))) == Data([4, 0, 0x80, 0x80] + zeros(60)))
    }

    @Test("Values up to 512 KiB fit, padding included")
    func sizeLimit() throws {
        let largest = SealedFormat.maximumPlaintextLength - 2
        let blob = try PlaintextCoding.encode(.blob(Data(count: largest)))
        #expect(blob.count == SealedFormat.maximumPlaintextLength)
        #expect(throws: SealingError.valueTooLarge(byteCount: largest + 1)) {
            try PlaintextCoding.encode(.blob(Data(count: largest + 1)))
        }
        #expect(throws: SealingError.valueTooLarge(byteCount: largest + 1)) {
            try PlaintextCoding.encode(.text(String(repeating: "x", count: largest + 1)))
        }
    }

    static let invalid: [(String, [UInt8])] = [
        ("nothing", []),
        ("an unknown tag", [5, 0x80] + zeros(62)),
        ("another unknown tag", [0xFF, 0x80] + zeros(62)),
        ("a short integer", [1] + zeros(7)),
        ("a long integer", [1] + zeros(9)),
        ("a short real", [2] + zeros(7)),
        ("a padded integer", [1, 0x80] + zeros(62)),
        ("text without a marker", [3, 0x41] + zeros(62)),
        ("text of only zeros", [3] + zeros(63)),
        ("a nonzero byte after the marker", [3, 0x41, 0x80, 0x01] + zeros(60)),
        ("text padded too far", [3, 0x41, 0x80] + zeros(69)),
        ("text padded too little", [3] + Array(repeating: 0x78, count: 63) + [0x80] + zeros(4)),
        ("unpadded text", [3, 0x41, 0x80]),
        ("text that isn't UTF-8", [3, 0xFF, 0x80] + zeros(61)),
        ("an overlong UTF-8 sequence", [3, 0xC0, 0xAF, 0x80] + zeros(60)),
        ("a NULL with bytes", [0, 0x41, 0x80] + zeros(61)),
        ("a NULL without a marker", [0] + zeros(63)),
        ("an unpadded blob", [4, 0x80]),
    ]

    @Test("Anything else is rejected", arguments: invalid)
    func rejects(label: String, bytes: [UInt8]) {
        #expect(throws: SealingError.invalidPlaintext, "\(label)") {
            try PlaintextCoding.decode(Data(bytes))
        }
    }
}

private func zeros(_ count: Int) -> [UInt8] {
    Array(repeating: 0, count: count)
}
