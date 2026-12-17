import ModuleKit
import Testing

@testable import Shell

@MainActor
@Suite("Command palette")
struct PaletteTests {
    private func command(_ title: String, keywords: [String] = [], section: PaletteCommand.Section = .goTo)
        -> PaletteCommand
    {
        PaletteCommand(
            id: title, title: title, systemImage: "square", accent: .neutral, section: section, keywords: keywords
        ) {}
    }

    @Test("Ranks exact, prefix, word, keyword, contains, then scattered letters")
    func scoring() {
        #expect(PaletteSearch.score(command("Journal"), needle: "journal") == 100)
        #expect(PaletteSearch.score(command("Journal"), needle: "jour") == 80)
        #expect(PaletteSearch.score(command("Brain Training"), needle: "train") == 60)
        #expect(PaletteSearch.score(command("Settings", keywords: ["privacy"]), needle: "priv") == 40)
        #expect(PaletteSearch.score(command("Notebook"), needle: "book") == 30)
        #expect(PaletteSearch.score(command("Calendar"), needle: "cdr") == 10)
        #expect(PaletteSearch.score(command("Calendar"), needle: "xyz") == nil)
    }

    @Test("Ignores case and accents")
    func folding() {
        #expect(PaletteSearch.score(command("Café notes"), needle: PaletteSearch.normalize("CAFE")) == 80)
    }

    @Test("Sorts by section first, then score, then original order")
    func ordering() {
        let commands = [
            command("Preview day", section: .actions),
            command("Daily review"),
            command("Day"),
            command("Today"),
        ]
        let titles = PaletteSearch.filter(commands, query: "day").map(\.title)
        // Day is exact, Today contains it, and Daily review only has the letters in order.
        #expect(titles == ["Day", "Today", "Daily review", "Preview day"])
    }

    @Test("An empty query lists everything in order")
    func emptyQuery() {
        let commands = [command("B"), command("A")]
        #expect(PaletteSearch.filter(commands, query: "  ").map(\.title) == ["B", "A"])
    }

    @Test("Every module gets a Go to command, with its shortcut if it has one")
    func goToCommands() {
        let window = Fixtures.window()
        let goTo = window.paletteCommands.filter { $0.section == .goTo }
        #expect(goTo.map(\.title) == ["Today", "Assistant", "Email", "News", "Journal", "Design Gallery"])
        #expect(goTo.map(\.id).allSatisfy { $0.hasPrefix("go:") })
        #expect(goTo.first?.shortcut == "⌘1")
        // Palette-only modules aren't in the sidebar, so they have no ⌘ number.
        #expect(goTo.first { $0.title == "Design Gallery" }?.shortcut == nil)
    }

    @Test("Typing offers to ask the Assistant, last, as the owner's own request")
    func ask() throws {
        let window = Fixtures.window()
        #expect(window.paletteResults(for: "").allSatisfy { $0.section != .ask })

        let results = window.paletteResults(for: "  what's next & why?  ")
        let ask = try #require(results.last)
        #expect(ask.section == .ask)
        ask.perform()
        #expect(window.selection == "assistant")
        let request = try #require(window.context(for: "assistant").request)
        #expect(request.route.query["q"] == "what's next & why?")
        #expect(request.origin == .inApp)
    }

    @Test("No Ask command without an Assistant")
    func noAssistant() throws {
        let registry = try ModuleRegistry(validating: [FakeModule("home", group: .main, placement: .tab)])
        let window = WindowModel(app: AppModel(registry: registry))
        #expect(window.paletteResults(for: "hello").allSatisfy { $0.section != .ask })
    }

    @Test("Running a Go to command selects the module and closes the palette")
    func runGoTo() throws {
        let window = Fixtures.window()
        window.togglePalette()
        let journal = try #require(window.paletteResults(for: "journ").first)
        #expect(journal.title == "Journal")
        journal.perform()
        #expect(window.selection == "journal")
        #expect(!window.isPaletteOpen)
    }

    @Test("Preview commands set and clear the time of day")
    func previewCommands() throws {
        let window = Fixtures.window()
        try #require(window.paletteCommands.first { $0.id == "app:preview:night" }).perform()
        #expect(window.app.phaseOverride == .night)
        // The hero calls this "Back to now", so those words find it too.
        let followClock = try #require(window.paletteResults(for: "now").first { $0.id == "app:follow-clock" })
        followClock.perform()
        #expect(window.app.phaseOverride == nil)
    }

    @Test("The Settings command opens Settings")
    func settingsCommand() throws {
        let window = Fixtures.window()
        try #require(window.paletteCommands.first { $0.id == "app:settings" }).perform()
        #expect(window.isSettingsPresented)
    }

    @Test("Command IDs are unique, even when a module reuses the shell's names")
    func uniqueIDs() throws {
        let tricky = FakeModule("go", title: "Go", group: .tools) { _ in
            ["settings", "today", "ask", "settings"].map { id in
                PaletteCommand(id: id, title: id, systemImage: "square", accent: .neutral, section: .actions) {}
            }
        }
        let registry = try ModuleRegistry(validating: [FakeModule("today", group: .main, placement: .tab), tricky])
        let window = WindowModel(app: AppModel(registry: registry))
        let ids = window.paletteCommands.map(\.id)
        #expect(Set(ids).count == ids.count)
        // The module's own commands live in its namespace; its duplicate is dropped.
        #expect(ids.filter { $0.hasPrefix("go.") } == ["go.settings", "go.today", "go.ask"])
    }
}
