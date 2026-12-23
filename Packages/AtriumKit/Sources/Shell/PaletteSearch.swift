import Foundation
import ModuleKit

/// Ranks ⌘K commands for a query. Sections keep their order; within a section the best match comes first.
@MainActor
enum PaletteSearch {
    static func filter(_ commands: [PaletteCommand], query: String) -> [PaletteCommand] {
        let needle = normalize(query)
        guard !needle.isEmpty else { return commands }
        let scored = commands.enumerated().compactMap {
            index, command -> (command: PaletteCommand, score: Int, index: Int)? in
            score(command, needle: needle).map { (command, $0, index) }
        }
        return scored.sorted { a, b in
            if a.command.section != b.command.section { return a.command.section < b.command.section }
            if a.score != b.score { return a.score > b.score }
            return a.index < b.index
        }
        .map(\.command)
    }

    /// Higher is better; `nil` means no match.
    static func score(_ command: PaletteCommand, needle: String) -> Int? {
        let title = normalize(command.title)
        if title == needle { return 100 }
        if title.hasPrefix(needle) { return 80 }
        if words(in: title).contains(where: { $0.hasPrefix(needle) }) { return 60 }
        if command.keywords.flatMap({ words(in: normalize($0)) }).contains(where: { $0.hasPrefix(needle) }) {
            return 40
        }
        if title.contains(needle) { return 30 }
        if isSubsequence(needle, of: title) { return 10 }
        return nil
    }

    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func words(in text: String) -> [Substring] {
        text.split { !$0.isLetter && !$0.isNumber }
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var remaining = needle[...]
        for character in haystack where character == remaining.first {
            remaining = remaining.dropFirst()
            if remaining.isEmpty { return true }
        }
        return remaining.isEmpty
    }
}
