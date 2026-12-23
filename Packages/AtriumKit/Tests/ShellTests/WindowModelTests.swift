import Core
import Foundation
import ModuleKit
import SwiftUI
import Testing

@testable import Shell

@MainActor
@Suite("Window model")
struct WindowModelTests {
    private func path(_ ids: ModuleID...) -> NavigationPath { NavigationPath(ids) }

    @Test("Opens to the home module")
    func home() {
        let window = Fixtures.window()
        #expect(window.selection == "today")
        #expect(window.phoneTab == .module("today"))
        #expect(window.inboxPath.isEmpty && window.libraryPath.isEmpty)
        #expect(window.requests.isEmpty)
        #expect(!window.isPaletteOpen && !window.isSettingsPresented)
    }

    @Test("Selecting a module picks the right iPhone tab and stack")
    func phoneTabs() {
        let window = Fixtures.window()
        window.select("news")
        #expect(window.selection == "news")
        #expect(window.phoneTab == .inbox)
        #expect(window.inboxPath == path("news"))

        window.select("journal")
        #expect(window.phoneTab == .library)
        #expect(window.libraryPath == path("journal"))
        // The Inbox keeps its own stack while another tab is showing.
        #expect(window.inboxPath == path("news"))

        window.select("email")
        #expect(window.inboxPath == path("email"))

        window.select("assistant")
        #expect(window.phoneTab == .assistant)

        window.select("today")
        #expect(window.phoneTab == .module("today"))
    }

    @Test("Selecting closes the palette; an unknown module changes nothing")
    func selectEdgeCases() {
        let window = Fixtures.window()
        window.togglePalette()
        #expect(window.isPaletteOpen)
        window.select("missing")
        #expect(window.selection == "today")
        #expect(window.isPaletteOpen)
        window.select("email")
        #expect(!window.isPaletteOpen)
    }

    @Test("Opens atrium:// links as requests from outside Atrium")
    func links() throws {
        let window = Fixtures.window()
        #expect(window.open(url: URL(string: "atrium://journal/entry/42?mode=edit")!))
        #expect(window.selection == "journal")
        let request = try #require(window.context(for: "journal").request)
        #expect(request.route.path == ["entry", "42"])
        #expect(request.route.query == ["mode": "edit"])
        #expect(request.origin == .external)
        #expect(window.context(for: "news").request == nil)
    }

    @Test(
        "Ignores links it can't open",
        arguments: ["atrium://missing", "https://example.com", "atrium://Bad_ID", "atrium:"])
    func badLinks(link: String) throws {
        let window = Fixtures.window()
        #expect(!window.open(url: try #require(URL(string: link))))
        #expect(window.selection == "today")
        #expect(window.requests.isEmpty)
    }

    @Test("Every open is a new request, so the same link twice still reaches the module")
    func oneShotRequests() throws {
        let window = Fixtures.window()
        let link = URL(string: "atrium://journal/entry/7")!
        window.open(url: link)
        let first = try #require(window.context(for: "journal").request)
        window.open(url: link)
        let second = try #require(window.context(for: "journal").request)
        #expect(first.route == second.route)
        #expect(first.id != second.id)
    }

    @Test("Selecting a module plainly clears its request, and only its own")
    func selectClearsRequest() {
        let window = Fixtures.window()
        window.open(Route("journal", path: ["entry", "7"]), origin: .inApp)
        window.open(Route("email", path: ["inbox"]), origin: .inApp)
        window.select("journal")
        #expect(window.context(for: "journal").request == nil)
        #expect(window.context(for: "email").request?.route.path == ["inbox"])
    }

    @Test("A module's context navigates as the owner, opens the palette and previews a phase")
    func context() throws {
        let window = Fixtures.window()
        let context = window.context(for: "today")
        #expect(context.clockPhase == .morning)
        #expect(!context.isPreviewingDayPhase)

        context.navigate(Route("email", path: ["thread", "1"]))
        #expect(window.selection == "email")
        #expect(try #require(window.requests["email"]).origin == .inApp)

        context.openPalette()
        #expect(window.isPaletteOpen)

        context.previewDayPhase(.night)
        #expect(window.app.phase == .night)
        #expect(window.context(for: "today").isPreviewingDayPhase)
        context.previewDayPhase(nil)
        #expect(window.app.phaseOverride == nil)
    }

    @Test("A context outliving its window does nothing")
    func staleContext() {
        let app = Fixtures.app()
        var window: WindowModel? = Fixtures.window(in: app)
        let context = window!.context(for: "today")
        window = nil
        context.navigate(Route("email"))
        context.openPalette()
        context.previewDayPhase(.night)
        #expect(app.phaseOverride == nil)
    }

    @Test("Tapping a module's tab shows it fresh, as the sidebar does")
    func tapModuleTabs() throws {
        let window = Fixtures.window()
        window.open(Route("assistant", query: ["q": "hello"]), origin: .inApp)
        window.open(Route("today", path: ["agenda"]), origin: .external)
        window.togglePalette()

        window.selectPhoneTab(.assistant)
        #expect(window.selection == "assistant")
        #expect(window.phoneTab == .assistant)
        #expect(window.context(for: "assistant").request == nil)
        // Only the tapped module starts fresh.
        #expect(window.context(for: "today").request != nil)
        #expect(!window.isPaletteOpen)

        window.selectPhoneTab(.module("today"))
        #expect(window.selection == "today")
        #expect(window.phoneTab == .module("today"))
        #expect(window.context(for: "today").request == nil)
    }

    @Test("Tapping Inbox or Library keeps their stacks and the selection")
    func tapListTabs() {
        let window = Fixtures.window()
        window.select("news")
        window.select("journal")
        window.selectPhoneTab(.inbox)
        #expect(window.phoneTab == .inbox)
        #expect(window.inboxPath == path("news"))
        #expect(window.libraryPath == path("journal"))
        // The module on top of the Inbox notes itself when it appears, not when the tab is tapped.
        #expect(window.selection == "journal")
        window.noteVisible("news")
        #expect(window.selection == "news")

        window.selectPhoneTab(.library)
        #expect(window.phoneTab == .library)
        #expect(window.inboxPath == path("news"))
    }

    @Test("Without an Assistant, its tab changes nothing")
    func tapMissingAssistant() throws {
        let registry = try ModuleRegistry(validating: [FakeModule("home", group: .main, placement: .tab)])
        let window = WindowModel(app: AppModel(registry: registry))
        window.selectPhoneTab(.assistant)
        #expect(window.selection == "home")
        #expect(window.phoneTab == .module("home"))
    }

    @Test("Notes the module on screen without touching the stacks")
    func noteVisible() {
        let window = Fixtures.window()
        window.select("news")
        window.noteVisible("today")
        #expect(window.selection == "today")
        #expect(window.phoneTab == .inbox)
        #expect(window.inboxPath == path("news"))
        window.noteVisible("missing")
        #expect(window.selection == "today")
    }

    @Test("Settings closes the palette")
    func settings() {
        let window = Fixtures.window()
        window.togglePalette()
        window.showSettings()
        #expect(window.isSettingsPresented)
        #expect(!window.isPaletteOpen)
    }

    @Test("Windows navigate independently")
    func independentWindows() {
        let app = Fixtures.app()
        let first = Fixtures.window(in: app)
        let second = Fixtures.window(in: app)
        first.select("journal")
        first.togglePalette()
        #expect(second.selection == "today")
        #expect(!second.isPaletteOpen)
        // The time of day is shared.
        first.context(for: "today").previewDayPhase(.evening)
        #expect(second.app.phase == .evening)
    }
}
