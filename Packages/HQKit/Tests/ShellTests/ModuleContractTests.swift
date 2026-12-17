import Foundation
import ModuleKit
import Testing

@testable import Shell

/// Spike C7: a module plugs into the shell through ModuleKit alone. These two modules exist only in this
/// test, and the shell knows nothing about them, yet they get a sidebar place, palette entries, their own
/// commands and deep links.
@MainActor
@Suite("Module contract (spike C7)")
struct ModuleContractTests {
    private func registry(log: Recorder) throws -> ModuleRegistry {
        try ModuleRegistry(validating: [
            FakeModule("home", title: "Home", group: .main, placement: .tab),
            FakeModule("plants", title: "Plants", group: .bodyAndMind, summary: "Water reminders.") { context in
                [
                    PaletteCommand(
                        id: "water",
                        title: "Water the ferns",
                        systemImage: "drop",
                        accent: .neutral,
                        section: .actions,
                        keywords: ["garden"]
                    ) {
                        log.events.append("watered")
                        context.navigate(Route("plants", path: ["log"]))
                    }
                ]
            },
            FakeModule("recipes", title: "Recipes", group: .reflect, order: 2, placement: .inbox),
        ])
    }

    private func window(log: Recorder = Recorder()) throws -> WindowModel {
        Fixtures.window(in: AppModel(registry: try registry(log: log)))
    }

    @Test("Unknown modules get a sidebar place and Go to commands")
    func sidebarAndPalette() throws {
        let window = try window()
        let sidebar = window.registry.sidebarSections.flatMap(\.modules).map(\.title)
        #expect(sidebar == ["Home", "Plants", "Recipes"])
        #expect(window.paletteResults(for: "recip").first?.title == "Recipes")
        #expect(window.paletteResults(for: "water").first?.title == "Plants")  // From its summary.
    }

    @Test("A module's own commands run with its context, under its namespace")
    func moduleCommands() throws {
        let log = Recorder()
        let window = try window(log: log)
        let water = try #require(window.paletteResults(for: "garden").first { $0.id == "plants.water" })
        water.perform()
        #expect(log.events == ["watered"])
        #expect(window.selection == "plants")
        let request = try #require(window.context(for: "plants").request)
        #expect(request.route.path == ["log"])
        #expect(request.origin == .inApp)
    }

    @Test("Deep links reach modules the shell has never heard of")
    func deepLinks() throws {
        let window = try window()
        #expect(window.open(url: Route("recipes", path: ["soup"]).url))
        #expect(window.selection == "recipes")
        #expect(window.phoneTab == .inbox)
        #expect(window.context(for: "recipes").request?.route.path == ["soup"])
    }
}

@MainActor
final class Recorder {
    var events: [String] = []
}
