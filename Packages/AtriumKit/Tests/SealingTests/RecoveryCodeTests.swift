import Testing

@testable import Sealing

@Suite("Recovery codes")
struct RecoveryCodeTests {
    /// The code whose random values are 0 to 25.
    static let code = RecoveryCode(randomValues: (0..<26).map { UInt8($0) })

    // MARK: - Against an independent implementation

    // These come from `scripts/sealing-reference.py`, written from docs/privacy/encryption-format.md.

    @Test("A code's check characters, groups and written form match an independent implementation")
    func knownAnswer() {
        #expect(Self.code.characters == "0123456789ABCDEFGHJKMNPQRSWX")
        #expect(Self.code.groups == ["0123", "4567", "89AB", "CDEF", "GHJK", "MNPQ", "RSWX"])
        #expect(Self.code.formatted == "0123-4567-89AB-CDEF-GHJK-MNPQ-RSWX")
    }

    @Test(
        "Other codes match it too",
        arguments: [
            ([UInt8](repeating: 0, count: 26), "0000000000000000000000000000"),
            ([UInt8](repeating: 31, count: 26), "ZZZZZZZZZZZZZZZZZZZZZZZZZZEE"),
            ((5...30).map { UInt8($0) }, "56789ABCDEFGHJKMNPQRSTVWXYMF"),
        ]
    )
    func otherKnownAnswers(randomValues: [UInt8], characters: String) {
        #expect(RecoveryCode(randomValues: randomValues).characters == characters)
    }

    static let typed: [(String, Result<RecoveryCode, RecoveryCodeError>)] = [
        ("0123-4567-89ab-cdef-ghjk-mnpq-rswx", .success(code)),
        ("0123 4567 89AB CDEF GHJK MNPQ RSWX", .success(code)),
        ("0123 4567 89ab cdef ghjk mnpq rswx", .success(code)),
        ("0123\n4567\n89AB\nCDEF\nGHJK\nMNPQ\nRSWX", .success(code)),
        ("Ol23-4567-89AB-CDEF-GHJK-MNPQ-RSWX", .success(code)),
        ("oi23-4567-89AB-CDEF-GHJK-MNPQ-RSWX", .success(code)),
        ("0I23-4567-89AB-CDEF-GHJK-MNPQ-RSWX", .success(code)),
        ("  0123-4567-89AB-CDEF-GHJK-MNPQ-RSWX  ", .success(code)),
        ("0123\u{2013}4567\u{2013}89AB\u{2013}CDEF\u{2013}GHJK\u{2013}MNPQ\u{2013}RSWX", .success(code)),
        ("0122456789ABCDEFGHJKMNPQRSWX", .failure(.typo)),
        ("0123465789ABCDEFGHJKMNPQRSWX", .failure(.typo)),
        ("0123456789ABCDEFGHJKMNPQRSW", .failure(.wrongLength(27))),
        ("0123456789ABCDEFGHJKMNPQRSWX0", .failure(.wrongLength(29))),
        ("", .failure(.wrongLength(0))),
        ("0123456789UBCDEFGHJKMNPQRSWX", .failure(.invalidCharacter)),
        ("0123456789uBCDEFGHJKMNPQRSWX", .failure(.invalidCharacter)),
        // é in place of a character is skipped, so a character is missing.
        ("0123456789\u{00E9}BCDEFGHJKMNPQRSWX", .failure(.wrongLength(27))),
        // é added is skipped.
        ("0123456789\u{00E9}ABCDEFGHJKMNPQRSWX", .success(code)),
        // An accent typed as a code point of its own is skipped, and the letter before it read. A `Character`
        // would hold both, as Á.
        ("0123456789A\u{0301}BCDEFGHJKMNPQRSWX", .success(code)),
        // A full-width 0 isn't ASCII, so it's skipped.
        ("\u{FF10}123456789ABCDEFGHJKMNPQRSWX", .failure(.wrongLength(27))),
    ]

    @Test("Typed codes read as the independent implementation reads them", arguments: typed)
    func reading(text: String, expected: Result<RecoveryCode, RecoveryCodeError>) throws {
        switch expected {
        case .success(let code): #expect(try RecoveryCode(typed: text) == code)
        case .failure(let error): #expect(throws: error) { try RecoveryCode(typed: text) }
        }
    }

    // MARK: - New codes

    @Test("New codes read back from how Atrium writes them, and from their groups")
    func roundTrip() throws {
        for _ in 0..<100 {
            let code = RecoveryCode.generate()
            #expect(try RecoveryCode(typed: code.formatted) == code)
            #expect(try RecoveryCode(typed: code.characters.lowercased()) == code)
            #expect(try RecoveryCode(typed: code.groups.joined(separator: " ")) == code)
            #expect(code.groups.count == RecoveryCode.groupCount)
            #expect(code.groups.allSatisfy { $0.count == RecoveryCode.groupLength })
        }
    }

    @Test("New codes differ, and their random characters use every character")
    func randomness() {
        let codes = (0..<1_000).map { _ in RecoveryCode.generate() }
        #expect(Set(codes.map(\.characters)).count == codes.count)
        let used = Set(codes.flatMap { $0.characters.prefix(RecoveryCode.randomLength) })
        #expect(used == Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ"))
    }

    @Test("A code comes from the generator it's given")
    func fromGenerator() {
        var first = SplitMix64(seed: 7)
        var second = SplitMix64(seed: 7)
        var other = SplitMix64(seed: 8)
        let code = RecoveryCode.generate(using: &first)
        #expect(RecoveryCode.generate(using: &second) == code)
        #expect(RecoveryCode.generate(using: &other) != code)
    }

    // MARK: - What the check characters catch

    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    @Test("Every wrong character is caught, in every place")
    func oneWrongCharacter() {
        for code in [Self.code] + (0..<10).map({ _ in RecoveryCode.generate() }) {
            let characters = Array(code.characters)
            for index in characters.indices {
                for replacement in Self.alphabet where replacement != characters[index] {
                    var typed = characters
                    typed[index] = replacement
                    #expect(throws: RecoveryCodeError.typo) { try RecoveryCode(typed: String(typed)) }
                }
            }
        }
    }

    @Test("Every swap of two different characters is caught, near or far")
    func swaps() {
        for code in [Self.code] + (0..<10).map({ _ in RecoveryCode.generate() }) {
            let characters = Array(code.characters)
            for first in characters.indices {
                for second in characters.indices where second > first && characters[first] != characters[second] {
                    var typed = characters
                    typed.swapAt(first, second)
                    #expect(throws: RecoveryCodeError.typo) { try RecoveryCode(typed: String(typed)) }
                }
            }
        }
    }

    @Test("Any mistake in two places changes a sum, so it's caught")
    func twoPlaces() {
        // The sums are linear, so a mistake changes them by the sums of the changes alone, whatever the code.
        // That's every pair of places, and every pair of nonzero changes.
        var missed = 0
        var change = [UInt8](repeating: 0, count: RecoveryCode.length)
        for first in 0..<RecoveryCode.length {
            for second in (first + 1)..<RecoveryCode.length {
                for firstChange in UInt8(1)...31 {
                    for secondChange in UInt8(1)...31 {
                        change[first] = firstChange
                        change[second] = secondChange
                        if RecoveryChecksum.sums(of: change) == (0, 0) { missed += 1 }
                    }
                }
                change[first] = 0
                change[second] = 0
            }
        }
        #expect(missed == 0)
    }

    // MARK: - Checking groups

    @Test("A group matches what's typed for it, forgivingly")
    func groupMatches() {
        let code = Self.code
        #expect(code.group(2, matches: "89AB"))
        #expect(code.group(2, matches: " 89 ab "))
        #expect(code.group(0, matches: "Ol23"))
        #expect(code.group(6, matches: "rswx"))
    }

    @Test(
        "A group doesn't match anything else",
        arguments: [(0, "0124"), (1, "0123"), (2, "89A"), (2, "89ABC"), (2, ""), (2, "89AU"), (2, "89A\u{00C9}")]
    )
    func groupDoesntMatch(index: Int, text: String) {
        #expect(!Self.code.group(index, matches: text))
    }

    // MARK: - Keeping the code out of logs

    @Test("The code never shows in descriptions or debug output")
    func hidden() {
        let code = RecoveryCode.generate()
        var dumped = ""
        dump(code, to: &dumped)
        for text in [String(describing: code), String(reflecting: code), "\(code)", dumped] {
            #expect(!code.groups.contains { text.contains($0) }, "\(text)")
        }
    }

    @Test("A mistake's description never repeats what was typed")
    func errorsHideTheCode() {
        let typed = "0122-4567-89AB-CDEF-GHJK-MNPQ-RSWX"
        do {
            _ = try RecoveryCode(typed: typed)
            Issue.record("A typo was read as a code")
        } catch {
            #expect(error == .typo)
            #expect(!Self.code.groups.dropFirst().contains { error.description.contains($0) })
        }
    }

    // MARK: - The arithmetic

    @Test("α's powers are every nonzero value, so α³¹ is 1")
    func alpha() {
        #expect(Set((0..<31).map { RecoveryChecksum.alphaPower($0) }) == Set(UInt8(1)...31))
        #expect(RecoveryChecksum.alphaPower(31) == 1)
    }

    @Test("Multiplying works as in a field: it commutes, distributes and has inverses")
    func field() {
        let values = UInt8(0)...31
        for a in values {
            #expect(RecoveryChecksum.multiply(a, 0) == 0)
            #expect(RecoveryChecksum.multiply(a, 1) == a)
            if a != 0 { #expect(RecoveryChecksum.multiply(a, RecoveryChecksum.inverse(a)) == 1) }
            for b in values {
                #expect(RecoveryChecksum.multiply(a, b) == RecoveryChecksum.multiply(b, a))
                for c in values {
                    let product = RecoveryChecksum.multiply(a, b ^ c)
                    #expect(product == RecoveryChecksum.multiply(a, b) ^ RecoveryChecksum.multiply(a, c))
                }
            }
        }
    }

    @Test("Products are taken modulo x⁵ + x² + 1")
    func modulus() {
        // x⁴ · x = x⁵, which is x² + 1.
        #expect(RecoveryChecksum.multiply(0b1_0000, 0b10) == 0b101)
        // x⁴ · x⁴ = x⁸ = x³ · x⁵, which is x³ · (x² + 1) = x⁵ + x³, and so x³ + x² + 1.
        #expect(RecoveryChecksum.multiply(0b1_0000, 0b1_0000) == 0b1101)
    }
}

/// A small, fast generator with a fixed seed, so a test gets the same numbers each run. Not for real codes.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
