import Core
import EmbeddedSites
import Foundation
import ModuleKit
import Testing

@testable import AIHub

@MainActor
@Suite("Assistant")
struct AssistantTests {
    private let module = AssistantModule(log: SignInLog(.memory(SignInRecord())))
    private let ask = Route(.assistant, query: ["q": "  what's next?  "])

    // MARK: Links

    @Test("A link can choose a site, whoever sends it", arguments: [RouteRequest.Origin.inApp, .external])
    func siteLinks(origin: RouteRequest.Origin) {
        let claude = RouteRequest(Route(.assistant, path: ["Claude"]), origin: origin)
        #expect(AssistantModule.site(in: claude, among: ChatSites.all) == ChatSites.claude)
        let chatGPT = RouteRequest(Route(.assistant, path: ["chatgpt"]), origin: origin)
        #expect(AssistantModule.site(in: chatGPT, among: ChatSites.all) == ChatSites.chatGPT)
    }

    @Test("A link without a known site leaves the site as it is")
    func noSite() {
        #expect(AssistantModule.site(in: nil, among: ChatSites.all) == nil)
        let plain = RouteRequest(Route(.assistant), origin: .inApp)
        #expect(AssistantModule.site(in: plain, among: ChatSites.all) == nil)
        let unknown = RouteRequest(Route(.assistant, path: ["gemini"]), origin: .inApp)
        #expect(AssistantModule.site(in: unknown, among: ChatSites.all) == nil)
    }

    @Test("Shows the owner's own question from ⌘K")
    func ownQuestion() {
        #expect(AssistantModule.question(in: RouteRequest(ask, origin: .inApp)) == "what's next?")
    }

    @Test(
        "Never shows text from outside Atrium as the owner's question",
        arguments: [RouteRequest.Origin.external, .launchArgument]
    )
    func outsideQuestion(origin: RouteRequest.Origin) {
        #expect(AssistantModule.question(in: RouteRequest(ask, origin: origin)) == nil)
    }

    @Test("No request, or an empty question, shows nothing")
    func noQuestion() {
        #expect(AssistantModule.question(in: nil) == nil)
        let empty = RouteRequest(Route(.assistant, query: ["q": "   "]), origin: .inApp)
        #expect(AssistantModule.question(in: empty) == nil)
    }

    @Test("⌘K can open each site")
    func paletteCommands() {
        var opened: [Route] = []
        var context = ModuleContext.inert
        context.navigate = { opened.append($0) }
        let commands = module.paletteCommands(context: context)
        #expect(commands.map(\.title) == ["Open ChatGPT", "Open Claude"])
        #expect(commands.map(\.id) == ["open.chatgpt", "open.claude"])
        for command in commands { command.perform() }
        #expect(opened == [Route(.assistant, path: ["chatgpt"]), Route(.assistant, path: ["claude"])])
    }

    // MARK: The sites

    @Test("The sites' IDs and stores never change: a new store would sign the owner out")
    func fixedIdentities() {
        #expect(ChatSites.all.map(\.id) == ["chatgpt", "claude"])
        #expect(ChatSites.chatGPT.dataStoreID == UUID(uuidString: "41FFAF52-24BC-4CC2-9561-9A80084AB81C"))
        #expect(ChatSites.claude.dataStoreID == UUID(uuidString: "D050011F-C6B0-4941-A505-FDEBE8CBF783"))
    }

    @Test(
        "ChatGPT's pages",
        arguments: [
            ("https://chatgpt.com/", Page.Kind.site),
            ("https://chatgpt.com/c/123", .site),
            ("https://chatgpt.com/auth/login", .signIn),
            ("https://auth.openai.com/log-in", .signIn),
            ("https://appleid.apple.com/auth/authorize", .signIn),
            ("https://help.openai.com/", .elsewhere),
        ]
    )
    func chatGPTPages(address: String, kind: Page.Kind) throws {
        let url = try #require(URL(string: address))
        let page = try #require(ChatSites.chatGPT.page(at: url))
        #expect(page.kind == kind)
    }

    @Test(
        "Claude's pages",
        arguments: [
            ("https://claude.ai/", Page.Kind.site),
            ("https://claude.ai/new", .site),
            ("https://claude.ai/chat/123", .site),
            ("https://claude.ai/login", .signIn),
            ("https://claude.ai/magic-link", .signIn),
            ("https://support.anthropic.com/", .elsewhere),
        ]
    )
    func claudePages(address: String, kind: Page.Kind) throws {
        let url = try #require(URL(string: address))
        let page = try #require(ChatSites.claude.page(at: url))
        #expect(page.kind == kind)
    }

    @Test("Each site starts at its own home page, over https, with a store of its own")
    func homes() {
        for site in ChatSites.all {
            #expect(site.home.scheme == "https")
            #expect(site.page(at: site.home)?.kind == .site)
        }
        #expect(Set(ChatSites.all.map(\.dataStoreID)).count == ChatSites.all.count)
    }

    // MARK: The sign-in test

    /// Dates as ISO 8601 days, in UTC.
    private let day = { (date: Date) in date.formatted(.iso8601.year().month().day()) }

    /// Noon UTC on a day, so the day is the same wherever the tests run.
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test("Before any use, the test says so")
    func notUsed() {
        let lines = SignInTestLines(SignInSummary(), date: day)
        #expect(lines.headline == "Not used yet")
        #expect(lines.kind == nil)
        #expect(lines.details.isEmpty)
        #expect(lines.progress == 0)
    }

    @Test("Used but never signed in")
    func notSignedIn() {
        let lines = SignInTestLines(SignInSummary(daysUsed: 1, lastUsed: date(2027, 3, 1)), date: day)
        #expect(lines.headline == "Not signed in yet")
        #expect(lines.details == ["Used on 1 day, last on 2027-03-01"])
    }

    @Test("Signed in: how long, since when, and how far toward the goal")
    func signedIn() {
        let summary = SignInSummary(
            signedInSince: date(2027, 3, 1),
            daysSignedIn: 12,
            longestDays: 12,
            daysUsed: 9,
            lastUsed: date(2027, 3, 13)
        )
        let lines = SignInTestLines(summary, date: day)
        #expect(lines.headline == "Signed in for 12 days")
        #expect(lines.kind == nil)
        #expect(
            lines.details == [
                "Since 2027-03-01", "Sign-ins needed since the first: 0", "Used on 9 days, last on 2027-03-13",
            ]
        )
        #expect(lines.progress == 12.0 / 30)
    }

    @Test("Signed in today")
    func today() {
        let summary = SignInSummary(signedInSince: date(2027, 3, 1), daysSignedIn: 0, longestDays: 0)
        #expect(SignInTestLines(summary, date: day).headline == "Signed in today")
    }

    @Test("Signed out after a sign-in: the longest one shows, and the test hasn't passed")
    func signedOut() {
        let summary = SignInSummary(
            longestDays: 10, signInsNeededSinceFirst: 1, daysUsed: 4, lastUsed: date(2027, 3, 11))
        let lines = SignInTestLines(summary, date: day)
        #expect(lines.headline == "Signed out: a sign-in page appeared")
        #expect(lines.kind == .warning)
        #expect(lines.details.prefix(2) == ["Longest sign-in: 10 days", "Sign-ins needed since the first: 1"])
        #expect(lines.progress == 10.0 / 30)
    }

    @Test("A sign-in that lasted 30 days passes, and the ring is full")
    func passed() {
        let summary = SignInSummary(signedInSince: date(2027, 3, 1), daysSignedIn: 31, longestDays: 31)
        let lines = SignInTestLines(summary, date: day)
        #expect(lines.headline == "Passed: a sign-in lasted 31 days")
        #expect(lines.kind == .success)
        #expect(lines.progress == 1)
    }
}
