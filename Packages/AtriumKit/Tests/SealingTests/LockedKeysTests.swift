import Foundation
import Testing

@testable import Sealing

#if canImport(CryptoKit)
import CryptoKit
#endif

@Suite("The locked copy of the keys")
struct LockedKeysTests {
    // From `scripts/sealing-reference.py`, written from docs/privacy/encryption-format.md: the key 0x00 to
    // 0x1f alone, then with the key 0x20 to 0x3f, locked with `RecoveryCodeTests.code` and the nonce 0xa0 to
    // 0xab. A fixed nonce makes them repeatable; Atrium never reuses one.
    static let oneKey = "hqr1.9170e41f.oKGio6Slpqeoqaqr5Cz4CiFvYeNG7muwx1zdcgirPXMoqxqaE4c3UdRia+n17b/vMMHYKlnhlTCtO53H"
    static let twoKeys =
        "hqr1.9170e41f+ad2b5c52.oKGio6Slpqeoqaqr5Cz4CiFvYeNG7muwx1zdcgirPXMoqxqaE4c3UdRia+kLPBdwEBfxP3pW+nu+vp"
        + "Bb3y/Q3GgqpyvcJuFp1q1O2IOek+yVgaEQuyqBZu3LIsE="

    static let firstID = KeyID(rawValue: "9170e41f")!
    static let secondID = KeyID(rawValue: "ad2b5c52")!

    // MARK: - Reading the text

    @Test("The text gives the key IDs, in order, and reads back exactly")
    func parse() throws {
        let one = try LockedKeys(parsing: Self.oneKey)
        #expect(one.keyIDs == [Self.firstID])
        #expect(one.text == Self.oneKey)
        let two = try LockedKeys(parsing: Self.twoKeys)
        #expect(two.keyIDs == [Self.firstID, Self.secondID])
        #expect(two.text == Self.twoKeys)
    }

    @Test("Up to 16 keys are read")
    func mostKeys() throws {
        let ids = (0..<16).map { KeyID(bytes: [0, 0, 0, UInt8($0)]) }
        let text = LockedKeys(keyIDs: ids, box: Data(count: LockedKeys.boxLength(keyCount: 16))).text
        #expect(try LockedKeys(parsing: text).keyIDs == ids)
    }

    static let box = Data(count: LockedKeys.boxLength(keyCount: 1)).base64EncodedString()
    static let malformed: [String] = [
        "",
        "hqr1",
        "hqr1.",
        "hqr1..",
        "hqr1.9170e41f",
        "hqr1.9170e41f.",
        "hqr1..\(box)",
        "hqr1.9170E41F.\(box)",
        "hqr1.9170e41.\(box)",
        "hqr1.9170e41f+.\(box)",
        "hqr1.+9170e41f.\(box)",
        "hqr1.9170e41f,ad2b5c52.\(Data(count: LockedKeys.boxLength(keyCount: 2)).base64EncodedString())",
        "hqr1.9170e41f.\(box).extra",
        " hqr1.9170e41f.\(box)",
        "HQR1.9170e41f.\(box)",
        "hqr01.9170e41f.\(box)",
        "hqr.9170e41f.\(box)",
        // A sealed value isn't a locked copy.
        "hq1.9170e41f.\(box)",
        // A box for another number of keys.
        "hqr1.9170e41f.\(Data(count: LockedKeys.boxLength(keyCount: 2)).base64EncodedString())",
        "hqr1.9170e41f+ad2b5c52.\(box)",
        "hqr1.9170e41f.\(Data(count: LockedKeys.boxLength(keyCount: 1) - 1).base64EncodedString())",
        // Base64 without its "=" padding, with a line break, or with the URL-safe alphabet.
        "hqr1.9170e41f.\(box.dropLast(1))",
        "hqr1.9170e41f.\(box.prefix(8))\n\(box.dropFirst(8))",
        "hqr1.9170e41f.\(Data(repeating: 0xFF, count: 60).base64EncodedString().replacingOccurrences(of: "/", with: "_"))",
        // Base64 with stray bits after the last byte: another spelling of the same bytes. Two keys' box is
        // 92 bytes, which base64 ends with one "=".
        "hqr1.9170e41f+ad2b5c52.\(Data(count: LockedKeys.boxLength(keyCount: 2)).base64EncodedString().dropLast(2))B=",
    ]

    @Test("Anything else is rejected", arguments: malformed)
    func rejects(text: String) {
        #expect(throws: LockedKeysError.malformed) { try LockedKeys(parsing: text) }
    }

    @Test("More than 16 keys, or longer text, is rejected before it's read")
    func tooLong() {
        let ids = (0..<17).map { KeyID(bytes: [0, 0, 0, UInt8($0)]) }
        let seventeen = LockedKeys(keyIDs: ids, box: Data(count: LockedKeys.boxLength(keyCount: 17))).text
        #expect(throws: LockedKeysError.malformed) { try LockedKeys(parsing: seventeen) }
        let long = "hqr1.9170e41f." + String(repeating: "A", count: 4 * 10_000)
        #expect(throws: LockedKeysError.malformed) { try LockedKeys(parsing: long) }
    }

    @Test(
        "A copy from a newer Atrium is named",
        arguments: [("hqr2.9170e41f.\(box)", "hqr2"), ("hqr2", "hqr2"), ("hqr10.a.b.c", "hqr10")]
    )
    func newerVersion(text: String, version: String) {
        #expect(throws: LockedKeysError.unsupportedVersion(version)) { try LockedKeys(parsing: text) }
    }

    #if canImport(CryptoKit)
    // MARK: - Locking and unlocking

    static let firstKey = try! ContentKey(rawRepresentation: Data((0x00...0x1F).map { UInt8($0) }))
    static let secondKey = try! ContentKey(rawRepresentation: Data((0x20...0x3F).map { UInt8($0) }))
    static let nonce = try! AES.GCM.Nonce(data: Data((0xA0...0xAB).map { UInt8($0) }))

    @Test("Locking matches an independent implementation")
    func knownAnswers() throws {
        let code = RecoveryCodeTests.code
        #expect(try LockedKeys.lock([Self.firstKey], with: code, nonce: Self.nonce).text == Self.oneKey)
        #expect(
            try LockedKeys.lock([Self.firstKey, Self.secondKey], with: code, nonce: Self.nonce).text == Self.twoKeys)
    }

    @Test("The independent implementation's copies unlock with the code, keys in order")
    func unlockKnownAnswers() throws {
        let code = RecoveryCodeTests.code
        #expect(try LockedKeys(parsing: Self.oneKey).unlock(with: code) == [Self.firstKey])
        #expect(try LockedKeys(parsing: Self.twoKeys).unlock(with: code) == [Self.firstKey, Self.secondKey])
    }

    @Test("The recovery key matches an independent implementation")
    func recoveryKey() {
        let expected = "f9229100628cea9e1440d20aea3462af7d9acf173a381649383d02cdffd47550"
        let key = RecoveryCodeTests.code.recoveryKey.withUnsafeBytes { Data($0) }
        #expect(key.map { String(format: "%02x", $0) }.joined() == expected)
    }

    @Test("Up to 16 keys lock and unlock, and locking twice gives different text")
    func roundTrip() throws {
        let code = RecoveryCode.generate()
        for count in [1, 2, 16] {
            let keys = (0..<count).map { _ in ContentKey.generate() }
            let first = try LockedKeys.lock(keys, with: code)
            let second = try LockedKeys.lock(keys, with: code)
            #expect(first.text != second.text)
            #expect(try LockedKeys(parsing: first.text).unlock(with: code) == keys)
            #expect(try second.unlock(with: code) == keys)
        }
    }

    @Test("A copy holds 1 to 16 keys", arguments: [0, 17])
    func keyCount(count: Int) {
        let keys = (0..<count).map { _ in ContentKey.generate() }
        #expect(throws: LockedKeysError.invalidKeyCount(count)) {
            try LockedKeys.lock(keys, with: RecoveryCode.generate())
        }
    }

    @Test("Another code doesn't open a copy, even one that differs by a character")
    func wrongCode() throws {
        let locked = try LockedKeys(parsing: Self.oneKey)
        #expect(throws: LockedKeysError.wrongCode) { try locked.unlock(with: RecoveryCode.generate()) }
        // The code from the random values 0 to 24, then 26.
        let nearlyTheSame = RecoveryCode(randomValues: (0..<25).map { UInt8($0) } + [26])
        #expect(throws: LockedKeysError.wrongCode) { try locked.unlock(with: nearlyTheSame) }
    }

    @Test("A changed copy doesn't open, whichever byte changed")
    func tampering() throws {
        let locked = try LockedKeys(parsing: Self.twoKeys)
        for index in locked.box.indices {
            var box = locked.box
            box[index] ^= 0x01
            #expect(throws: LockedKeysError.wrongCode, "byte \(index)") {
                try LockedKeys(keyIDs: locked.keyIDs, box: box).unlock(with: RecoveryCodeTests.code)
            }
        }
    }

    @Test("Its key IDs can't be changed or reordered without the code")
    func idsAreAuthenticated() throws {
        let locked = try LockedKeys(parsing: Self.twoKeys)
        let changed = [[Self.secondID, Self.firstID], [Self.firstID, KeyID(rawValue: "00000000")!]]
        for ids in changed {
            #expect(throws: LockedKeysError.wrongCode) {
                try LockedKeys(keyIDs: ids, box: locked.box).unlock(with: RecoveryCodeTests.code)
            }
        }
    }

    @Test("A copy whose keys don't have the IDs it lists is rejected, even when it opens")
    func keysMustMatchIDs() throws {
        let code = RecoveryCodeTests.code
        let wrongIDs = [Self.secondID]
        let box = try AES.GCM.seal(
            Self.firstKey.rawRepresentation, using: code.recoveryKey,
            authenticating: Data(LockedKeys.header(for: wrongIDs).utf8)
        )
        let forged = LockedKeys(keyIDs: wrongIDs, box: try #require(box.combined))
        #expect(throws: LockedKeysError.malformed) { try forged.unlock(with: code) }
    }
    #endif
}
