import ModuleKit
import Testing

@testable import Placeholders

@MainActor
@Suite("Placeholders")
struct PlaceholderTests {
    @Test("Every placeholder says when it arrives and what it brings")
    func catalog() {
        for module in PlaceholderCatalog.all {
            #expect(module.arrives.hasPrefix("Phase"), "\(module.descriptor.id)")
            #expect(module.highlights.count >= 3, "\(module.descriptor.id)")
            #expect(module.descriptor.systemImage == module.descriptor.accent.systemImage)
        }
    }
}
