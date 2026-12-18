import Foundation
import Testing

@testable import Sealing

@Suite("Field addresses and key IDs")
struct NamesTests {
    @Test("Plain table and column names are accepted", arguments: ["notes", "sealedNotes", "_private", "a1", "A_b_9"])
    func plainName(name: String) throws {
        let address = try FieldAddress(table: name, column: name, row: UUID())
        #expect(address.table == name && address.column == name)
    }

    @Test(
        "Other names are rejected",
        arguments: ["", "1notes", "my notes", "my-notes", "notes.title", "\"notes\"", "notes\u{0}", "café", "ｎｏｔｅｓ"]
    )
    func otherName(name: String) {
        #expect(throws: SealingError.invalidName(name)) { try FieldAddress(table: name, column: "title", row: UUID()) }
        #expect(throws: SealingError.invalidName(name)) { try FieldAddress(table: "notes", column: name, row: UUID()) }
    }

    @Test("A key ID is 8 lowercase hex digits", arguments: ["0123abcd", "00000000", "ffffffff", "9170e41f"])
    func keyID(text: String) {
        #expect(KeyID(rawValue: text)?.description == text)
    }

    @Test(
        "Anything else isn't a key ID",
        arguments: ["", "0123abc", "0123abcde", "0123ABCD", "0123abcg", " 0123abc", "0123-abc", "０１２３abcd"]
    )
    func notKeyID(text: String) {
        #expect(KeyID(rawValue: text) == nil)
    }

    @Test("A key ID writes its bytes as hex")
    func keyIDBytes() {
        #expect(KeyID(bytes: [0x00, 0x0F, 0xA0, 0xFF]).rawValue == "000fa0ff")
    }
}
