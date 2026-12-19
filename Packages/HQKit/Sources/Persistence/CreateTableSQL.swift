/// Reads a `CREATE TABLE` statement, as SQLite keeps it in `sqlite_schema`.
enum CreateTableSQL {
    /// Whether the statement has a `CHECK` constraint.
    ///
    /// SQLite has no pragma that lists a table's `CHECK` constraints, so this looks for the `CHECK` keyword
    /// outside string literals, quoted names and comments. It's a reserved word, so it can only be a name
    /// in quotes.
    static func hasCheckConstraint(_ sql: String) -> Bool {
        words(in: sql).contains { $0.uppercased() == "CHECK" }
    }

    /// The bare words in `sql`, such as keywords, names that aren't quoted and numbers, in order. String
    /// literals, quoted names and comments are skipped.
    static func words(in sql: String) -> [String] {
        let bytes = Array(sql.utf8)
        var words: [String] = []
        var index = 0
        while index < bytes.count {
            let next = index + 1 < bytes.count ? bytes[index + 1] : nil
            switch bytes[index] {
            case .singleQuote, .doubleQuote, .backtick:
                // A doubled quote inside stands for the quote itself. It needs no special case: the scan
                // stops at the first quote of the pair, and the second opens the rest, which it skips too.
                index = end(of: [bytes[index]], in: bytes, after: index + 1)
            case .openBracket:
                index = end(of: [.closeBracket], in: bytes, after: index + 1)
            case .hyphen where next == .hyphen:
                index = end(of: [.newline], in: bytes, after: index + 2)
            case .slash where next == .asterisk:
                index = end(of: [.asterisk, .slash], in: bytes, after: index + 2)
            case let byte where byte.isWordByte:
                let start = index
                while index < bytes.count, bytes[index].isWordByte {
                    index += 1
                }
                words.append(String(decoding: bytes[start..<index], as: UTF8.self))
            default:
                index += 1
            }
        }
        return words
    }

    /// The index just past the first `closing` at or after `start`, or the end of `bytes` if there isn't
    /// one.
    private static func end(of closing: [UInt8], in bytes: [UInt8], after start: Int) -> Int {
        var index = start
        while index + closing.count <= bytes.count {
            if bytes[index..<index + closing.count].elementsEqual(closing) { return index + closing.count }
            index += 1
        }
        return bytes.count
    }
}

extension UInt8 {
    fileprivate static let singleQuote = UInt8(ascii: "'")
    fileprivate static let doubleQuote = UInt8(ascii: "\"")
    fileprivate static let backtick = UInt8(ascii: "`")
    fileprivate static let openBracket = UInt8(ascii: "[")
    fileprivate static let closeBracket = UInt8(ascii: "]")
    fileprivate static let hyphen = UInt8(ascii: "-")
    fileprivate static let newline = UInt8(ascii: "\n")
    fileprivate static let slash = UInt8(ascii: "/")
    fileprivate static let asterisk = UInt8(ascii: "*")

    /// Whether the byte can be part of a bare word: an ASCII letter or digit, `_`, `$`, or any byte of a
    /// character beyond ASCII, as SQLite reads names.
    fileprivate var isWordByte: Bool {
        switch self {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "$"), 0x80...:
            true
        default:
            false
        }
    }
}
