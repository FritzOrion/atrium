import AppModules
import ModuleKit
import Testing

/// The real module list, checked before it can stop the app at launch.
@MainActor
@Suite("The app's modules")
struct AppModulesTests {
    private let registry = AppModules.makeRegistry()

    @Test("The list is valid: unique, well-formed IDs and one Assistant")
    func valid() throws {
        _ = try ModuleRegistry(validating: AppModules.all)
        #expect(registry.home.id == .today)
        #expect(registry.assistant?.id == .assistant)
    }

    @Test("Every planned module is in the build")
    func everyPlannedModule() {
        let planned: [ModuleID] = [
            .today, .assistant, .planner, .tasks, .calendar, .booking, .important, .email, .news, .workouts,
            .brain, .journal, .insights, .gallery,
        ]
        #expect(Set(registry.descriptors.map(\.id)) == Set(planned))
    }

    @Test("⌘1–⌘9 follow the sidebar in PLAN.md §4.1")
    func shortcuts() {
        let numbered = registry.sidebarModules.compactMap { descriptor in
            registry.shortcutNumber(for: descriptor.id).map { (number: $0, id: descriptor.id) }
        }
        #expect(numbered.map(\.number) == Array(1...9))
        #expect(
            numbered.map(\.id) == [
                .today, .assistant, .planner, .tasks, .calendar, .booking, .important, .email, .news,
            ]
        )
    }

    @Test("iPhone places follow PLAN.md §4.2")
    func phonePlaces() {
        #expect(registry.descriptors(placedOnPhone: .tab).map(\.id) == [.today, .planner])
        #expect(registry.descriptors(placedOnPhone: .inbox).map(\.id) == [.important, .email, .news])
        #expect(registry.descriptors(placedOnPhone: .assistant).map(\.id) == [.assistant])
        #expect(
            Set(registry.descriptors(placedOnPhone: .library).map(\.id))
                == [.tasks, .calendar, .booking, .workouts, .brain, .journal, .insights, .gallery]
        )
    }

    @Test("The design gallery is a tool, reached from ⌘K and the Library")
    func gallery() throws {
        let gallery = try #require(registry.descriptor(.gallery))
        #expect(gallery.visibility == .paletteOnly)
        #expect(gallery.group == .tools)
        #expect(!registry.sidebarModules.contains { $0.id == .gallery })
    }

    @Test("Every module has a title, a short title and a one-line summary")
    func descriptors() {
        for descriptor in registry.descriptors {
            #expect(!descriptor.title.isEmpty)
            #expect(!descriptor.shortTitle.isEmpty)
            #expect(descriptor.shortTitle.count <= 12, "\(descriptor.id): the iPhone tab label is too long")
            #expect(descriptor.summary.hasSuffix("."), "\(descriptor.id): the summary should be a sentence")
        }
    }
}
