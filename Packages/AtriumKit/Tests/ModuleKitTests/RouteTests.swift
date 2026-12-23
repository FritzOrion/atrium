import Foundation
import Testing

@testable import ModuleKit

@Suite("Module IDs and routes")
struct RouteTests {
    @Test("Valid module IDs", arguments: ["today", "brain-training", "a1", "x"])
    func validIDs(raw: String) {
        #expect(ModuleID(rawValue: raw).isValid)
    }

    @Test("Invalid module IDs", arguments: ["", "Today", "1abc", "-x", "a_b", "a b", "café", "a/b"])
    func invalidIDs(raw: String) {
        #expect(!ModuleID(rawValue: raw).isValid)
    }

    @Test("Parses module, path and query")
    func parse() throws {
        let route = try #require(Route(url: URL(string: "Atrium://Journal/entry/2026-01-02?mode=edit&empty")!))
        #expect(route.module == "journal")
        #expect(route.path == ["entry", "2026-01-02"])
        #expect(route.query == ["mode": "edit", "empty": ""])
    }

    @Test("A bare module link has no path or query")
    func bare() throws {
        let route = try #require(Route(url: URL(string: "atrium://today")!))
        #expect(route == Route("today"))
        #expect(route.url.absoluteString == "atrium://today")
    }

    @Test(
        "Rejects other schemes and bad hosts",
        arguments: [
            "https://today", "atrium://", "atrium:///entry", "atrium://in_valid/x", "atrium://9lives",
            "mailto:a@example.com",
        ]
    )
    func rejects(link: String) throws {
        let url = try #require(URL(string: link))
        #expect(Route(url: url) == nil)
    }

    @Test("Round-trips awkward text in the path and query")
    func roundTrip() throws {
        let route = Route(
            "assistant",
            path: ["a b", "c/d", "50%"],
            query: ["q": "Plan Q3 & review: 1+1=2? #focus", "empty": "", "emoji": "☀️"]
        )
        let parsed = try #require(Route(url: route.url))
        #expect(parsed == route)
    }

    @Test("Query keys come out sorted, so a route has one URL")
    func stableURL() {
        let route = Route("news", query: ["b": "2", "a": "1"])
        #expect(route.url.absoluteString == "atrium://news?a=1&b=2")
    }

    @Test("Empty path segments are dropped, so every route round-trips")
    func emptySegments() throws {
        let route = Route("gallery", path: ["", "a", "", "b", ""])
        #expect(route.path == ["a", "b"])
        #expect(route.url.absoluteString == "atrium://gallery/a/b")
        #expect(try #require(Route(url: route.url)) == route)
        #expect(Route("gallery", path: [""]) == Route("gallery"))
    }

    @Test("Each request is new, even for the same route")
    func requests() {
        let route = Route("gallery", path: ["controls"])
        let first = RouteRequest(route, origin: .inApp)
        let second = RouteRequest(route, origin: .inApp)
        #expect(first.id != second.id)
        #expect(first != second)
        #expect(first.route == second.route)
    }
}
