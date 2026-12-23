import Foundation
import Testing

@testable import Shell

/// The in-app list (Settings → Privacy & data) and `docs/privacy/data-map.md` must list the same places
/// (ADR 0013, CLAUDE.md rule 10). Each place has the same ID in both.
@Suite("Privacy & data list")
struct PrivacyCatalogTests {
    /// The IDs in the first column of the data map's "Where data lives" table.
    private static func dataMapIDs() throws -> [String] {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // ShellTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // AtriumKit
            .deletingLastPathComponent()  // Packages
            .deletingLastPathComponent()
        let map = try String(contentsOf: repository.appending(path: "docs/privacy/data-map.md"), encoding: .utf8)

        // The table runs from its heading to the next heading.
        let heading = try #require(map.range(of: "## Where data lives"))
        let rest = map[heading.upperBound...]
        let table = rest.range(of: "\n## ").map { rest[..<$0.lowerBound] } ?? rest

        // Rows look like "| `devices` | **The owner's Mac…** | …".
        return table.split(separator: "\n").compactMap { row in
            let cells = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let id = cells.first, id.count > 2, id.hasPrefix("`"), id.hasSuffix("`") else { return nil }
            return String(id.dropFirst().dropLast())
        }
    }

    @Test("The app lists every place in the data map, and nothing else")
    func matchesDataMap() throws {
        let documented = try Self.dataMapIDs()
        #expect(documented.count >= 18)
        #expect(Set(PrivacyCatalog.places.map(\.id)) == Set(documented))
    }

    @Test("IDs are unique and every entry is filled in")
    func entries() {
        let places = PrivacyCatalog.places
        #expect(Set(places.map(\.id)).count == places.count)
        for place in places {
            #expect(![place.name, place.systemImage, place.holds, place.whoCanRead, place.keptFor].contains(""))
        }
    }
}
