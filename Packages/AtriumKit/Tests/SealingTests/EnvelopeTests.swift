import Foundation
import Testing

@testable import Sealing

@Suite("Sealed values as text")
struct EnvelopeTests {
    static let keyID = KeyID(rawValue: "0123abcd")!
    /// The shortest box: a nonce, a tag and one byte of ciphertext.
    static let box = Data((0..<29).map { UInt8($0) })
    static let encodedBox = box.base64EncodedString()

    @Test("The text is the version, the key ID and the box in base64")
    func text() {
        #expect(Envelope(keyID: Self.keyID, box: Self.box).text == "hq1.0123abcd.\(Self.encodedBox)")
    }

    @Test("Reading the text gives back the key ID and the box")
    func parse() throws {
        let envelope = try Envelope(parsing: "hq1.0123abcd.\(Self.encodedBox)")
        #expect(envelope == Envelope(keyID: Self.keyID, box: Self.box))
    }

    @Test("Boxes up to the largest plaintext are read")
    func largestBox() throws {
        let box = Data(count: SealedFormat.nonceLength + SealedFormat.maximumPlaintextLength + SealedFormat.tagLength)
        let text = Envelope(keyID: Self.keyID, box: box).text
        #expect(try Envelope(parsing: text).box == box)
    }

    static let malformed: [String] = [
        "",
        "hq1",
        "hq1.",
        "hq1..",
        "hq1.0123abcd",
        "hq1.0123abcd.",
        "hq1.0123ABCD.\(encodedBox)",
        "hq1.0123abc.\(encodedBox)",
        "hq1.0123abcde.\(encodedBox)",
        "hq1.0123abcd.\(encodedBox).extra",
        // Base64 without its "=" padding, with a line break, or with the URL-safe alphabet.
        "hq1.0123abcd.\(encodedBox.dropLast(1))",
        "hq1.0123abcd.\(encodedBox.prefix(8))\n\(encodedBox.dropFirst(8))",
        "hq1.0123abcd.\(Data(repeating: 0xFF, count: 30).base64EncodedString().replacingOccurrences(of: "/", with: "_"))",
        " hq1.0123abcd.\(encodedBox)",
        "Atrium1.0123abcd.\(encodedBox)",
        "hq01.0123abcd.\(encodedBox)",
        "hq.0123abcd.\(encodedBox)",
        // Base64 with stray bits after the last byte: other spellings of the same bytes.
        "hq1.0123abcd.\(Data(count: 31).base64EncodedString().dropLast(3))B==",
        "hq1.0123abcd.\(Data(count: 32).base64EncodedString().dropLast(2))B=",
        // Too short: a nonce and a tag, but no ciphertext.
        "hq1.0123abcd.\(Data(count: 28).base64EncodedString())",
    ]

    @Test("Anything else is rejected", arguments: malformed)
    func rejects(text: String) {
        #expect(throws: SealingError.malformed) { try Envelope(parsing: text) }
    }

    // Separate from `rejects`, which would print these long arguments.
    @Test("A box one byte too long, or longer text, is rejected before it's read")
    func tooLong() {
        let box = Data(
            count: SealedFormat.nonceLength + SealedFormat.maximumPlaintextLength + SealedFormat.tagLength + 1)
        #expect(throws: SealingError.malformed) { try Envelope(parsing: "hq1.0123abcd.\(box.base64EncodedString())") }
        let text = "hq1.0123abcd." + String(repeating: "A", count: 4 * 200_000)
        #expect(throws: SealingError.malformed) { try Envelope(parsing: text) }
    }

    @Test(
        "A newer version is named",
        arguments: [
            ("hq2.0123abcd.\(encodedBox)", "hq2"), ("hq2", "hq2"), ("hq10.a.b.c", "hq10"),
            ("hq123456789.x", "hq123456789"),
        ]
    )
    func newerVersion(text: String, version: String) {
        #expect(throws: SealingError.unsupportedVersion(version)) { try Envelope(parsing: text) }
    }

    @Test("The additional data joins the version, key ID, table, column and row with zero bytes")
    func additionalData() throws {
        let row = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let address = try FieldAddress(table: "sealedNotes", column: "title", row: row)
        let expected = "hq1\u{0}0123abcd\u{0}sealedNotes\u{0}title\u{0}6f9619ff-8b86-d011-b42d-00c04fc964ff"
        #expect(SealedFormat.additionalData(keyID: Self.keyID, address: address) == Data(expected.utf8))
    }
}
