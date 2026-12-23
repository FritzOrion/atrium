import DesignSystem
import Testing

@testable import ModuleKit

@MainActor
@Suite("Module registry")
struct RegistryTests {
    private func error(for modules: [any AtriumModule]) -> ModuleRegistry.ValidationError? {
        do {
            _ = try ModuleRegistry(validating: modules)
            return nil
        } catch {
            return error
        }
    }

    @Test("Rejects an empty, invalid or duplicate list")
    func validation() {
        #expect(error(for: []) == .empty)
        #expect(error(for: [TestModule("Bad ID")]) == .invalidID("Bad ID"))
        #expect(
            error(for: [TestModule("journal"), TestModule("news"), TestModule("journal")]) == .duplicateID("journal"))
        #expect(error(for: [TestModule("journal")]) == nil)
    }

    @Test("Rejects a second Assistant")
    func oneAssistant() {
        let modules = [
            TestModule("today", group: .main, placement: .tab),
            TestModule("ask", group: .main, order: 1, placement: .assistant),
            TestModule("chat", group: .main, order: 2, placement: .assistant),
        ]
        #expect(error(for: modules) == .multipleAssistants(["ask", "chat"]))
    }

    @Test("A palette-only module lives in the iPhone Library", arguments: [PhonePlacement.tab, .inbox, .assistant])
    func paletteOnlyPlacement(placement: PhonePlacement) {
        let modules = [TestModule("today"), TestModule("tool", placement: placement, visibility: .paletteOnly)]
        #expect(error(for: modules) == .paletteOnlyOutsideLibrary("tool"))
        #expect(error(for: [TestModule("today"), TestModule("tool", visibility: .paletteOnly)]) == nil)
    }

    @Test("Every error explains itself")
    func descriptions() {
        let errors: [ModuleRegistry.ValidationError] = [
            .empty, .invalidID("X"), .duplicateID("x"), .multipleAssistants(["a", "b"]),
            .paletteOnlyOutsideLibrary("x"),
        ]
        #expect(errors.allSatisfy { !$0.description.isEmpty })
        #expect(ModuleRegistry.ValidationError.multipleAssistants(["a", "b"]).description.contains("a, b"))
    }

    @Test("Sorts by group, then order, then ID")
    func sorting() throws {
        let registry = try ModuleRegistry(validating: [
            TestModule("zeta", group: .reflect, order: 0),
            TestModule("beta", group: .plan, order: 1),
            TestModule("alpha", group: .plan, order: 1),
            TestModule("home", group: .main, order: 0),
            TestModule("first", group: .plan, order: 0),
        ])
        #expect(registry.descriptors.map(\.id) == ["home", "first", "alpha", "beta", "zeta"])
        #expect(registry.home.id == "home")
    }

    @Test("Palette-only modules stay out of the sidebar and its shortcuts")
    func paletteOnly() throws {
        let registry = try ModuleRegistry(validating: [
            TestModule("tool", group: .main, order: 0, visibility: .paletteOnly),
            TestModule("home", group: .main, order: 1),
            TestModule("tasks", group: .plan),
        ])
        #expect(registry.home.id == "home")
        #expect(registry.sidebarSections.map(\.group) == [.main, .plan])
        #expect(registry.sidebarSections.flatMap(\.modules).map(\.id) == ["home", "tasks"])
        #expect(registry.shortcutNumber(for: "tool") == nil)
        #expect(registry.shortcutNumber(for: "home") == 1)
        #expect(registry.module("tool") != nil)
    }

    @Test("Only the first nine sidebar modules get ⌘1–⌘9")
    func shortcuts() throws {
        let modules = (0..<11).map { TestModule(ModuleID(rawValue: "m\($0)"), order: $0) }
        let registry = try ModuleRegistry(validating: modules)
        #expect(registry.shortcutNumber(for: "m0") == 1)
        #expect(registry.shortcutNumber(for: "m8") == 9)
        #expect(registry.shortcutNumber(for: "m9") == nil)
        #expect(registry.shortcutNumber(for: "missing") == nil)
    }

    @Test("Finds modules by phone placement")
    func phonePlacement() throws {
        let registry = try ModuleRegistry(validating: [
            TestModule("today", group: .main, placement: .tab),
            TestModule("assistant", group: .main, order: 1, placement: .assistant),
            TestModule("email", group: .inbox, placement: .inbox),
            TestModule("news", group: .inbox, order: 1, placement: .inbox),
        ])
        #expect(registry.descriptors(placedOnPhone: .inbox).map(\.id) == ["email", "news"])
        #expect(registry.descriptors(placedOnPhone: .assistant).map(\.id) == ["assistant"])
        #expect(registry.descriptors(placedOnPhone: .library).isEmpty)
        #expect(registry.assistant?.id == "assistant")
        #expect(registry.descriptor("missing") == nil)
        #expect(registry.descriptor("email")?.title == "Email")
    }

    @Test("The Library groups its modules as the sidebar does")
    func librarySections() throws {
        let registry = try ModuleRegistry(validating: [
            TestModule("today", group: .main, placement: .tab),
            TestModule("journal", group: .reflect),
            TestModule("tasks", group: .plan),
            TestModule("gallery", group: .tools, visibility: .paletteOnly),
            TestModule("workouts", group: .bodyAndMind, order: 1),
        ])
        let sections = registry.sections(placedOnPhone: .library)
        #expect(sections.map(\.group) == [.plan, .bodyAndMind, .reflect, .tools])
        #expect(sections.flatMap(\.modules).map(\.id) == ["tasks", "workouts", "journal", "gallery"])
        #expect(registry.assistant == nil)
    }

    @Test("A descriptor's glyph defaults to its accent's")
    func defaultGlyph() {
        let descriptor = ModuleDescriptor(
            id: "journal", title: "Journal", accent: .journal, group: .reflect, order: 0,
            phonePlacement: .library, summary: "Notes to self.")
        #expect(descriptor.systemImage == AccentRole.journal.systemImage)
        #expect(descriptor.shortTitle == "Journal")
    }
}
