import Foundation
import Testing

@testable import Sealing

#if canImport(CryptoKit)
import CryptoKit
#endif

@Suite("The backup format")
struct BackupFormatTests {
    // From `scripts/sealing-reference.py`, written from docs/privacy/encryption-format.md: the keys 0x00 to 0x1f and 0x20 to
    // 0x3f, the salt 0xc0 to 0xdf, the body key 0xe0 to 0xff, `LockedKeysTests.oneKey`, whose code was made on 25 December 2026
    // at 00:00:00.123 UTC, and a copy from a later version, which replaced two. A fixed salt and body key make them
    // repeatable. Atrium never reuses one.
    static let firstLine = "ab1.wMHCw8TFxsfIycrLzM3Oz9DR0tPU1dbX2Nna29zd3t8="
    static let keyLine = "9170e41f ML3YmWbvAH+cQWSi5T0WQGX7X8+O3GWcOFojauUwAS03d8c2TMKUP359awJchEe4"
    static let otherKeyLine = "ad2b5c52 LudwC56xu2pR2/TQn+K9WXgUxG0hNgD3xReIQ0hfmaxnuGQehLc+ukrzUrON8Hse"
    static let names =
        "fa2b48590f88839d8f9f6d52b5ac02d6 1b834902ed024ae375148f29fe852ec2"
    static let text =
        "\(firstLine)\n\(keyLine)\n\(otherKeyLine)\n\n1798156800123 \(LockedKeysTests.oneKey)\n5 hqr2.anything \(names)\n\n"
    static let withoutCode = "\(firstLine)\n\(keyLine)\n\n\n"
    /// How a header without a second key goes on, up to its copies.
    static let start = "\(firstLine)\n\(keyLine)\n\n"

    static let salt = Data(0xC0...0xDF)
    static let copies = [
        copy(LockedKeysTests.oneKey, madeAt: 1_798_156_800_123), copy("hqr2.anything", madeAt: 5, replaces: names),
    ]

    static func copy(_ text: String, madeAt: Int64, replaces: String = "") -> BackupHeader.LockedCopy {
        guard let copy = BackupHeader.LockedCopy(text: text, madeAt: madeAt, replaces: replaces) else {
            preconditionFailure("It doesn't fit on a line")
        }
        return copy
    }

    /// The header that the first `keyCount` keys open.
    static func header(keyCount: Int = 2, with copies: [BackupHeader.LockedCopy] = copies) throws -> BackupHeader {
        let sealedKeys = [keyLine, otherKeyLine].prefix(keyCount).compactMap { line -> BackupHeader.SealedKey? in
            let parts = line.split(separator: " ").map(String.init)
            guard let keyID = KeyID(rawValue: parts[0]), let box = Data(base64Encoded: parts[1]) else { return nil }
            return .init(keyID: keyID, box: box)
        }
        try #require(sealedKeys.count == keyCount)
        return BackupHeader(salt: salt, sealedKeys: sealedKeys, lockedCopies: copies)
    }

    // MARK: - The header

    @Test("The header matches an independent implementation, with recovery codes and without")
    func headerKnownAnswers() throws {
        #expect(try Self.header().bytes == Data(Self.text.utf8))
        #expect(try Self.header(keyCount: 1, with: []).bytes == Data(Self.withoutCode.utf8))
    }

    @Test("A header reads back exactly, whatever follows it", arguments: [text, withoutCode])
    func parse(text: String) throws {
        for body in [Data(), Data("\n\n".utf8), Data("5 hqr1.x\n\n".utf8), Data([0x00, 0xFF, 0x0A])] {
            let header = try BackupHeader(startOf: Data(text.utf8) + body)
            #expect(header.bytes == Data(text.utf8))
            #expect(try header == (text == Self.text ? Self.header() : Self.header(keyCount: 1, with: [])))
        }
    }

    @Test("A later version of the locked copy, and the first and last dates, are kept as they are")
    func lockedCopies() throws {
        for (text, date) in [("hqr2.anything", Int64(0)), (String(repeating: "~", count: 4000), 9_999_999_999_999)] {
            let copy = Self.copy(text, madeAt: date)
            #expect(try BackupHeader(startOf: Self.header(with: [copy]).bytes).lockedCopies == [copy])
        }
    }

    @Test("A header holds sixteen keys and sixteen copies, however long, and leaves out any more")
    func most() throws {
        let copies = (0..<17).map { index in
            Self.copy(
                String(repeating: "\(index % 10)", count: 4000), madeAt: 9_999_999_999_999 - Int64(index),
                replaces: Array(repeating: String(repeating: "f", count: 32), count: 100).joined(separator: " "))
        }
        let keys = try (0..<17).map { index in
            BackupHeader.SealedKey(
                keyID: try #require(KeyID(rawValue: String(format: "%08x", index))),
                box: Data(repeating: UInt8(index), count: 48))
        }
        let header = BackupHeader(salt: Self.salt, sealedKeys: keys, lockedCopies: copies)
        #expect(header.sealedKeys == Array(keys.prefix(16)))
        #expect(header.lockedCopies == Array(copies.prefix(16)))
        #expect(header.bytes.count <= BackupHeader.maximumLength)
        #expect(try BackupHeader(startOf: header.bytes + Data("body\n\n".utf8)) == header)

        let tooManyCopies = header.bytes.dropLast() + Data("1 hqr1.x\n\n".utf8)
        #expect(throws: BackupError.damaged) { try BackupHeader(startOf: Data(tooManyCopies)) }
        let tooManyKeys = (["\(Self.firstLine)"] + Array(repeating: Self.keyLine, count: 17)).joined(separator: "\n")
        #expect(throws: BackupError.damaged) { try BackupHeader(startOf: Data("\(tooManyKeys)\n\n\n".utf8)) }
    }

    @Test(
        "A locked copy that wouldn't be one short line is refused",
        arguments: ["", "hqr1 x", "hqr1\nx", "hqr1\r", "hqr1é", String(repeating: "x", count: 4001)]
    )
    func unfitCopy(text: String) {
        #expect(BackupHeader.LockedCopy(text: text, madeAt: 0, replaces: "") == nil)
    }

    @Test("A date outside 1970 to 2286 is refused", arguments: [-1, 10_000_000_000_000])
    func unfitDate(date: Int64) {
        #expect(BackupHeader.LockedCopy(text: "hqr1.x", madeAt: date, replaces: "") == nil)
    }

    @Test(
        "A list of replaced copies that no device writes is refused",
        arguments: [
            " ", "fa2b", names + " ", names.uppercased(), names.replacing(" ", with: "  "),
            Array(repeating: String(repeating: "f", count: 32), count: 101).joined(separator: " "),
        ])
    func unfitList(replaces: String) {
        #expect(BackupHeader.LockedCopy(text: "hqr1.x", madeAt: 0, replaces: replaces) == nil)
    }

    @Test(
        "A file that doesn't start as a backup does isn't one",
        arguments: ["", "ab1", "AB1.", " ab1.", "ab.", "ab0.", "ab01.", "ab1x.", "hq1.9170e41f.", "PK\u{3}", "\n\n\n"]
    )
    func notABackup(text: String) {
        #expect(throws: BackupError.notABackup) { try BackupHeader(startOf: Data(text.utf8)) }
    }

    @Test("A newer version is told apart", arguments: ["ab2.", "ab10.anything\nelse", "ab2.\(firstLine)\n\n"])
    func newerVersion(text: String) {
        #expect(throws: BackupError.newerVersion) { try BackupHeader(startOf: Data(text.utf8)) }
    }

    static let damaged: [String] = [
        "ab1.",
        firstLine,
        "\(firstLine)\n",
        // Without a key.
        "\(firstLine)\n\n",
        "\(firstLine)\n\n\n",
        "\(firstLine)\n\n5 hqr1.x\n\n",
        "\(firstLine)\n5 hqr1.x\n\n",
        // Without the empty line at the end.
        start,
        "\(start)5 hqr1.x\n",
        "\(start)5 hqr1.x",
        "\(firstLine)\n\(keyLine)\n5 hqr1.x\n\n",
        // Only a date or only a copy, and too much on a line.
        "\(start)5\n\n",
        "\(start)hqr1.x\n\n",
        "\(start)hqr1.x 5\n\n",
        "\(start)5 hqr1.x hqr1.y\n\n",
        "\(start)5 hqr1.x\n5\n\n",
        "\(firstLine)\n\(keyLine) x\n\n\n",
        "\(firstLine)\n\(keyLine)\n9170e41f\n\n\n",
        // Other spellings.
        "\(start)05 hqr1.x\n\n",
        "\(start)+5 hqr1.x\n\n",
        "\(start)-1 hqr1.x\n\n",
        "\(start)5.5 hqr1.x\n\n",
        "\(start)5  hqr1.x\n\n",
        "\(start) 5 hqr1.x\n\n",
        "\(start)5 hqr1.x \n\n",
        "\(start)5 hqr1.x  \(names)\n\n",
        "\(start)5 hqr1.x \(names) \n\n",
        "\(firstLine)\r\n\(keyLine)\n\n\n",
        "\(firstLine)\n\(keyLine)\r\n\n\n",
        "\(firstLine)\n9170E41F\(keyLine.dropFirst(8))\n\n\n",
        "\(firstLine)\n\(keyLine.replacing(" ", with: "  "))\n\n\n",
        // Other first lines.
        "ab1..\(firstLine.dropFirst(4))\n\(keyLine)\n\n\n",
        "\(firstLine).\n\(keyLine)\n\n\n",
        "ab1.9170e41f.\(firstLine.dropFirst(4))\n\(keyLine)\n\n\n",
        // Base64 without its "=" padding, with stray bits after the last byte, or of another length.
        "\(firstLine.dropLast())\n\(keyLine)\n\n\n",
        "\(firstLine.dropLast(2))9=\n\(keyLine)\n\n\n",
        "ab1.\(Data(count: 31).base64EncodedString())\n\(keyLine)\n\n\n",
        "ab1.\(Data(count: 33).base64EncodedString())\n\(keyLine)\n\n\n",
        "\(firstLine)\n9170e41f \(Data(count: 47).base64EncodedString())\n\n\n",
        "\(firstLine)\n9170e41f \(Data(count: 49).base64EncodedString())\n\n\n",
    ]

    @Test("Anything else that starts as a backup does is damaged", arguments: damaged)
    func damagedHeader(text: String) {
        #expect(throws: BackupError.damaged) { try BackupHeader(startOf: Data(text.utf8)) }
    }

    #if canImport(CryptoKit)
    // MARK: - The body

    static let bothKeys = [LockedKeysTests.firstKey, LockedKeysTests.secondKey]
    let keyring = Keyring(current: bothKeys[0])

    static func sealer(
        _ keyring: Keyring = Keyring(current: bothKeys[0], previous: [bothKeys[1]]),
        with copies: [BackupHeader.LockedCopy] = copies
    ) throws -> BackupSealer {
        try BackupSealer(keyring, copies, salt: salt, bodyKey: SymmetricKey(data: Data(0xE0...0xFF)))
    }

    /// Seals `plaintext`, given in pieces of this length, and gives the chunks.
    static func sealed(_ plaintext: Data, inPiecesOf length: Int = 1 << 16) throws -> [Data] {
        var sealer = try sealer()
        var body = Data()
        for start in stride(from: 0, to: plaintext.count, by: length) {
            body.append(try sealer.seal(plaintext.dropFirst(start).prefix(length)))
        }
        body.append(try sealer.finish())
        return stride(from: 0, to: body.count, by: BackupOpener.chunkLength).map {
            Data(body.dropFirst($0).prefix(BackupOpener.chunkLength))
        }
    }

    /// Opens chunks in order, the last as the last.
    static func opened(_ chunks: [Data], header: BackupHeader? = nil, keyring: Keyring) throws -> Data {
        var opener = try BackupOpener(header ?? Self.header(), keyring: keyring)
        return try chunks.indices.reduce(into: Data()) { plaintext, index in
            plaintext.append(try opener.open(chunks[index], isLast: index == chunks.count - 1))
        }
    }

    @Test("The sealed keys and a short body match an independent implementation, both ways, with either key")
    func bodyKnownAnswers() throws {
        #expect(try Self.sealer().header == Data(Self.text.utf8))
        #expect(try Self.sealer(keyring, with: []).header == Data(Self.withoutCode.utf8))
        let body = try #require(Data(base64Encoded: "5hZrpmLCNoCajnnwBRouQLSt+rtoCIgT7lRQuGI="))
        #expect(try Self.sealed(Data("Hello, Atrium".utf8)) == [body])
        for key in Self.bothKeys {
            #expect(try Self.opened([body], keyring: Keyring(current: key)) == Data("Hello, Atrium".utf8))
        }
    }

    @Test(
        "A full last chunk, and one with a byte after it, match an independent implementation",
        arguments: [
            (1_048_576, [1_048_592], "2471c1cd125ed451a7740eb669f4ce9600c30dca3ddb61efbbd3b078613fcddf"),
            (1_048_577, [1_048_592, 17], "e0af3fb81e6e1feaf2abd41c187669a9619e23dab1d8d3c2abe8c95ef488d8fe"),
        ])
    func fullChunks(length: Int, sealedLengths: [Int], digest: String) throws {
        let plaintext = Data((0..<length).map { UInt8(truncatingIfNeeded: $0) })
        let chunks = try Self.sealed(plaintext)
        #expect(chunks.map(\.count) == sealedLengths)
        #expect(try Self.sealed(plaintext, inPiecesOf: length) == chunks)
        #expect(SHA256.hash(data: Data(chunks.joined())).map { String(format: "%02x", $0) }.joined() == digest)
        #expect(try Self.opened(chunks, keyring: keyring) == plaintext)
    }

    @Test("Each backup has a salt and a body key of its own, so the same contents never look the same twice")
    func neverTheSame() throws {
        let backups = try [0, 1].map { _ in
            var sealer = try BackupSealer(with: keyring, lockedCopies: [])
            return try (BackupHeader(startOf: sealer.header), sealer.seal(Data("Hello, Atrium".utf8)) + sealer.finish())
        }
        #expect(backups[0].0.salt.count == 32)
        #expect(backups[0].0.salt != backups[1].0.salt)
        #expect(backups[0].0.sealedKeys != backups[1].0.sealedKeys)
        // The body's key isn't made from the salt, so another header alone would change this only in its tag.
        #expect(backups[0].1.prefix(13) != backups[1].1.prefix(13))
        for (header, body) in backups {
            #expect(try Self.opened([body], header: header, keyring: keyring) == Data("Hello, Atrium".utf8))
        }
    }

    @Test("A changed, cut or longer chunk doesn't open, whichever byte changed")
    func changedChunk() throws {
        let chunk = try #require(try Self.sealed(Data("Hello, Atrium".utf8)).first)
        var changed = chunk.indices.map { index in
            var chunk = chunk
            chunk[index] ^= 0x01
            return chunk
        }
        changed += chunk.indices.map { chunk.prefix($0) } + [chunk + [0]]
        for chunk in changed {
            #expect(throws: BackupError.damaged) { try Self.opened([chunk], keyring: keyring) }
        }
    }

    @Test("Chunks open only in their own places, and the last one only as the last")
    func misplacedChunks() throws {
        let chunks = try Self.sealed(Data(count: 2 * BackupSealer.chunkLength + 5))
        #expect(chunks.count == 3)
        #expect(throws: Never.self) { try Self.opened(chunks, keyring: keyring) }
        for order in [[0], [0, 1], [1, 2], [0, 2], [1, 0, 2], [0, 0, 1, 2], [0, 1, 1, 2], [0, 1, 2, 2]] {
            #expect(throws: BackupError.damaged, "\(order)") {
                try Self.opened(order.map { chunks[$0] }, keyring: keyring)
            }
        }
    }

    @Test("A body opens only under its own header")
    func changedHeader() throws {
        let chunks = try Self.sealed(Data("Hello, Atrium".utf8))
        let copies = Self.copies
        let date = Self.copy(LockedKeysTests.oneKey, madeAt: 1_798_156_800_124)
        let copy = Self.copy(LockedKeysTests.twoKeys, madeAt: 1_798_156_800_123)
        let list = Self.copy("hqr2.anything", madeAt: 5)
        for changed in [
            [date, copies[1]], [copy, copies[1]], [copies[0], list], [copies[1], copies[0]], [copies[0]], [],
        ] {
            let header = try Self.header(with: changed)
            #expect(throws: BackupError.damaged) { try Self.opened(chunks, header: header, keyring: keyring) }
        }
        #expect(throws: BackupError.damaged) {
            try Self.opened(chunks, header: Self.header(keyCount: 1), keyring: keyring)
        }
    }

    @Test("A key that isn't the current one opens a backup too, and without any it says so")
    func keys() throws {
        let chunks = try Self.sealed(Data("Hello, Atrium".utf8))
        let other = ContentKey.generate()
        for key in Self.bothKeys {
            let rotated = Keyring(current: other, previous: [key])
            #expect(try Self.opened(chunks, keyring: rotated) == Data("Hello, Atrium".utf8))
        }
        for keyring in [Keyring(current: other), nil] {
            #expect(throws: BackupError.missingKey) { try BackupOpener(Self.header(), keyring: keyring) }
        }
    }

    @Test("Two keys with the same ID each open what either sealed with both")
    func sharedKeyID() throws {
        let (first, second) = try KeyringTests.keysSharingAnID()
        let both = Keyring(current: first, previous: [second])
        for (writer, readers) in [
            (both, [Keyring(current: first), Keyring(current: second), both]), (Keyring(current: second), [both]),
        ] {
            var sealer = try BackupSealer(with: writer, lockedCopies: [])
            let body = try sealer.seal(Data("Hello, Atrium".utf8)) + sealer.finish()
            let header = try BackupHeader(startOf: sealer.header)
            for reader in readers {
                #expect(try Self.opened([body], header: header, keyring: reader) == Data("Hello, Atrium".utf8))
            }
        }
        var sealer = try BackupSealer(with: Keyring(current: second), lockedCopies: [])
        let header = try BackupHeader(startOf: sealer.header)
        #expect(throws: BackupError.damaged) { try BackupOpener(header, keyring: Keyring(current: first)) }
        _ = try sealer.finish()
    }
    #endif
}
