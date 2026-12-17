import Foundation
import ModuleKit
import Testing

@testable import Placeholders

@MainActor
@Suite("Placeholders")
struct PlaceholderTests {
    private let ask = Route(.assistant, query: ["q": "  what's next?  "])

    @Test("Shows the owner's own question from ⌘K")
    func ownQuestion() {
        #expect(ComingSoonModule.question(in: RouteRequest(ask, origin: .inApp)) == "what's next?")
    }

    @Test(
        "Never shows text from outside HQ as the owner's question",
        arguments: [RouteRequest.Origin.external, .launchArgument]
    )
    func outsideQuestion(origin: RouteRequest.Origin) {
        #expect(ComingSoonModule.question(in: RouteRequest(ask, origin: origin)) == nil)
    }

    @Test("No request, or an empty question, shows nothing")
    func noQuestion() {
        #expect(ComingSoonModule.question(in: nil) == nil)
        let empty = RouteRequest(Route(.assistant, query: ["q": "   "]), origin: .inApp)
        #expect(ComingSoonModule.question(in: empty) == nil)
    }

    @Test("Every placeholder says when it arrives and what it brings")
    func catalog() {
        for module in PlaceholderCatalog.all {
            #expect(module.arrives.hasPrefix("Phase"), "\(module.descriptor.id)")
            #expect(module.highlights.count >= 3, "\(module.descriptor.id)")
            #expect(module.descriptor.systemImage == module.descriptor.accent.systemImage)
        }
    }
}
