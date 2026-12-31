/// Atrium's recovery code: 28 characters that unlock the locked copy of the content keys (ADR 0018).
///
/// The first 26 characters are random, and the last 2 are check characters, which catch a mistyped code
/// before Atrium tries it. Atrium shows a code in 7 groups of 4, such as `0123-4567-89AB-CDEF-GHJK-MNPQ-RSWX`. The
/// format is in `docs/privacy/encryption-format.md` ("The recovery code"). Codes on paper depend on it, so a
/// change to it needs a new version.
///
/// A code is a secret, and Atrium never stores it. Its descriptions don't show it, so it can't reach a log by
/// accident: read `groups` or `formatted` to show it on purpose.
public struct RecoveryCode: Equatable, Sendable {
    /// How many characters a code has: 26 random ones and 2 check characters.
    public static let length = 28
    /// How many characters each group shows.
    public static let groupLength = 4
    /// How many groups a code shows.
    public static let groupCount = length / groupLength
    /// How many of the characters are random. They hold 26 × 5 = 130 random bits.
    static let randomLength = 26

    /// The characters' values, 0 to 31, the check values last.
    private let values: [UInt8]

    /// A new code, from the system's secure random generator.
    public static func generate() -> RecoveryCode {
        var generator = SystemRandomNumberGenerator()
        return generate(using: &generator)
    }

    /// A new code from `generator`. Only tests pass a generator other than the system's.
    static func generate(using generator: inout some RandomNumberGenerator) -> RecoveryCode {
        RecoveryCode(randomValues: (0..<randomLength).map { _ in UInt8.random(in: 0..<32, using: &generator) })
    }

    /// The code whose random characters have these 26 values, 0 to 31, with its check characters added.
    init(randomValues: [UInt8]) {
        precondition(
            randomValues.count == Self.randomLength && randomValues.allSatisfy { $0 < 32 },
            "A code has \(Self.randomLength) random values, each 0 to 31"
        )
        values = randomValues + RecoveryChecksum.checkValues(for: randomValues)
    }

    /// Reads a code as the owner typed it.
    ///
    /// It's forgiving: it skips everything but ASCII letters and digits, such as spaces, line breaks and
    /// dashes, reads letters in either case, and reads O as 0, and I and L as 1.
    ///
    /// - Throws: `RecoveryCodeError.invalidCharacter` for a U, which no code has, `.wrongLength` if there
    ///   aren't 28 letters and digits, and `.typo` if the check characters don't match the rest.
    public init(typed text: String) throws(RecoveryCodeError) {
        let values = try Self.values(typed: text)
        guard values.count == Self.length else { throw .wrongLength(values.count) }
        guard RecoveryChecksum.sums(of: values) == (0, 0) else { throw .typo }
        self.values = values
    }

    /// The code's 7 groups of 4 characters, in order.
    public var groups: [String] {
        stride(from: 0, to: Self.length, by: Self.groupLength).map { start in
            Self.text(of: values[start..<start + Self.groupLength])
        }
    }

    /// The code as Atrium writes it: 7 groups of 4, joined by hyphens.
    public var formatted: String {
        groups.joined(separator: "-")
    }

    /// The 28 characters in capitals, without hyphens. The recovery key comes from these.
    var characters: String {
        Self.text(of: values[...])
    }

    /// Whether `text` reads as group `index` (0 to 6) of this code, with the same forgiving rules as a whole
    /// code. Atrium checks two groups when it first shows a code, to make sure it's written down right.
    public func group(_ index: Int, matches text: String) -> Bool {
        precondition((0..<Self.groupCount).contains(index), "A code has \(Self.groupCount) groups")
        let start = index * Self.groupLength
        return (try? Self.values(typed: text)) == Array(values[start..<start + Self.groupLength])
    }

    // MARK: - Characters

    /// What the owner typed, in the characters of a code: the letters and digits in it, in capitals, read with the same
    /// forgiving rules. Atrium's other codes are written in these characters too, such as sync's setup codes.
    ///
    /// - Throws: `RecoveryCodeError.invalidCharacter` for a U, which no code has.
    package static func characters(typed text: String) throws(RecoveryCodeError) -> String {
        self.text(of: try values(typed: text)[...])
    }

    /// The 32 characters of Crockford's Base32. Each stands for its position. There's no I, L, O or U.
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ".utf8)

    private static func text(of values: ArraySlice<UInt8>) -> String {
        String(decoding: values.map { alphabet[Int($0)] }, as: UTF8.self)
    }

    /// The values of the ASCII letters and digits in `text`, in order.
    ///
    /// It goes through `text` one Unicode code point at a time, as the specification says, not one
    /// `Character` at a time. A letter with an accent typed as a separate code point is then the plain
    /// letter, and every implementation reads the same text the same way.
    private static func values(typed text: String) throws(RecoveryCodeError) -> [UInt8] {
        var values: [UInt8] = []
        for scalar in text.unicodeScalars where scalar.isASCII {
            let byte = UInt8(scalar.value)
            guard isLetterOrDigit(byte) else { continue }
            guard let value = value(of: byte) else { throw .invalidCharacter }
            values.append(value)
        }
        return values
    }

    /// The value an ASCII letter or digit stands for, or `nil` for U. Letters read in either case, O reads
    /// as 0, and I and L as 1.
    private static func value(of byte: UInt8) -> UInt8? {
        let capital = isLowercaseLetter(byte) ? byte - (UInt8(ascii: "a") - UInt8(ascii: "A")) : byte
        switch capital {
        case UInt8(ascii: "O"): return 0
        case UInt8(ascii: "I"), UInt8(ascii: "L"): return 1
        default: return alphabet.firstIndex(of: capital).map { UInt8($0) }
        }
    }

    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
            || isLowercaseLetter(byte)
    }

    private static func isLowercaseLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
    }
}

// The code never appears in descriptions, string interpolation, `dump` or the debugger.
extension RecoveryCode: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "a recovery code" }
    public var debugDescription: String { "RecoveryCode(hidden)" }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Why typed text isn't a recovery code.
///
/// The descriptions never include what was typed, so they're safe to log (CLAUDE.md rule 6).
public enum RecoveryCodeError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The text has a U, which no code has. It's most likely a V.
    case invalidCharacter
    /// The text has this many letters and digits, not 28.
    case wrongLength(Int)
    /// The check characters don't match the rest: a character is wrong, or two are swapped.
    case typo

    public var description: String {
        switch self {
        case .invalidCharacter: "the code has a U, which no recovery code has"
        case .wrongLength(let count): "the code has \(count) letters and digits, not \(RecoveryCode.length)"
        case .typo: "the code's check characters don't match the rest"
        }
    }
}

/// The check characters' arithmetic (docs/privacy/encryption-format.md, "Check characters").
///
/// It works in GF(32): values are polynomials over GF(2) of degree below 5, so adding is XOR, and products are
/// taken modulo x⁵ + x² + 1. α is the polynomial x, the value 2, and its powers α⁰ to α³⁰ are every nonzero
/// value. With two checks over 28 characters, every mistake in one or two places changes a sum.
enum RecoveryChecksum {
    /// x⁵ + x² + 1.
    static let modulus: UInt8 = 0b10_0101

    /// The product of `a` and `b`: shift and add, reducing whenever the degree reaches 5.
    static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var shifted = a
        var remaining = b
        var product: UInt8 = 0
        while remaining != 0 {
            if remaining & 1 == 1 { product ^= shifted }
            remaining >>= 1
            shifted <<= 1
            if shifted & 0b10_0000 != 0 { shifted ^= modulus }
        }
        return product
    }

    /// α to the power `exponent`.
    static func alphaPower(_ exponent: Int) -> UInt8 {
        power(2, exponent)
    }

    /// `a` to the power `exponent`.
    static func power(_ a: UInt8, _ exponent: Int) -> UInt8 {
        (0..<exponent).reduce(1) { result, _ in multiply(result, a) }
    }

    /// The value whose product with `a` is 1. Every nonzero `a` has a³¹ = 1, so it's a³⁰.
    static func inverse(_ a: UInt8) -> UInt8 {
        precondition(a != 0, "0 has no inverse")
        return power(a, 30)
    }

    /// The two sums that are 0 for a whole code: c₀ + c₁ + … and c₀ + α·c₁ + α²·c₂ + ….
    static func sums(of values: [UInt8]) -> (UInt8, UInt8) {
        var plain: UInt8 = 0
        var weighted: UInt8 = 0
        var weight: UInt8 = 1  // α⁰, then α¹, α² and so on
        for value in values {
            plain ^= value
            weighted ^= multiply(weight, value)
            weight = multiply(weight, 2)
        }
        return (plain, weighted)
    }

    /// The check values c₂₆ and c₂₇ that make both sums 0 for these 26 random values.
    ///
    /// With A and B the sums of the random values, the whole code needs A + c₂₆ + c₂₇ = 0 and
    /// B + α²⁶·c₂₆ + α²⁷·c₂₇ = 0. So c₂₇ = A + c₂₆, and c₂₆ = (B + α²⁷·A) / (α²⁶ + α²⁷).
    static func checkValues(for randomValues: [UInt8]) -> [UInt8] {
        let (a, b) = sums(of: randomValues)
        let first = multiply(b ^ multiply(alphaPower(27), a), inverse(alphaPower(26) ^ alphaPower(27)))
        return [first, a ^ first]
    }
}
