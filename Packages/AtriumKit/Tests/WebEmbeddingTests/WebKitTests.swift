import EmbeddedSites
import Foundation
import Testing
import WebKit

@testable import WebEmbedding

/// The tab with a real web view, on a page of the tests' own made at the site's address, so WebKit runs the
/// tab's code as it would on the site. Nothing goes to the network: every link the page follows is opened
/// outside, refused or blank.
///
/// These tests script only their own page. Atrium never scripts a site's pages (CLAUDE.md, "Web views").
///
/// WebKit drops a `mailto:` link that a script follows before asking the tab, so mail links aren't tested
/// here: `EmbeddedSitesTests` check the rule, and the owner's own clicks are checked by hand.
@MainActor
@Suite("A web tab in WebKit", .serialized)
struct WebKitTests {
    private static let page = """
        <!doctype html>
        <title>Test page</title>
        <a id="away" href="https://elsewhere.example.org/page">Away</a>
        <a id="new" href="https://elsewhere.example.org/new" target="_blank">New window</a>
        <a id="file" href="data:text/plain,hello" download="hello.txt">Download</a>
        """

    /// A tab showing the test page.
    private func openTab(log: SignInLog = SignInLog(.memory(SignInRecord()))) async throws -> (
        tab: WebTab, webView: WKWebView, opened: OpenedLinks
    ) {
        let (tab, opened) = makeTab(log: log)
        tab.start { $0.loadHTMLString(Self.page, baseURL: site.home) }
        let webView = try #require(tab.webView)
        await waitUntil("the page loads") { tab.page?.kind == .site && !tab.isLoading }
        return (tab, webView, opened)
    }

    private func run(_ script: String, in webView: WKWebView) async throws {
        _ = try await webView.evaluateJavaScript(script + "; true")
    }

    @Test("The page is the site's own, noted in the sign-in log")
    func loads() async throws {
        let log = SignInLog(.memory(SignInRecord()))
        let (tab, _, _) = try await openTab(log: log)
        #expect(tab.page == Page(kind: .site, foreignHost: nil))
        #expect(tab.problem == nil)
        #expect(log.record.events.map(\.kind) == [.used])
    }

    @Test("Clicking a link to another website opens it in the browser, and the page stays")
    func linkAway() async throws {
        let (tab, webView, opened) = try await openTab()
        try await run("document.getElementById('away').click()", in: webView)
        await waitUntil("the link opens outside") { !opened.urls.isEmpty }
        #expect(opened.urls == [url("https://elsewhere.example.org/page")])
        #expect(webView.url == site.home)
        #expect(tab.problem == nil)
    }

    @Test("A link to another website in a new window opens in the browser")
    func newWindowAway() async throws {
        let (tab, webView, opened) = try await openTab()
        try await run("document.getElementById('new').click()", in: webView)
        await waitUntil("the link opens outside") { !opened.urls.isEmpty }
        #expect(opened.urls == [url("https://elsewhere.example.org/new")])
        #expect(tab.popup == nil)
    }

    @Test("A download is refused and explained")
    func download() async throws {
        let (tab, webView, opened) = try await openTab()
        try await run("document.getElementById('file').click()", in: webView)
        await waitUntil("the download is refused") { tab.refusal != nil }
        #expect(tab.refusal == .download)
        #expect(opened.urls.isEmpty)
    }

    @Test("A window for Google's sign-in is refused and explained")
    func googleSignIn() async throws {
        let (tab, webView, opened) = try await openTab()
        try await run("window.open('https://accounts.google.com/o/oauth2/v2/auth')", in: webView)
        await waitUntil("Google's sign-in is refused") { tab.refusal != nil }
        #expect(tab.refusal == .googleSignIn)
        #expect(tab.popup == nil)
        #expect(opened.urls.isEmpty)
    }

    @Test("A sign-in window opens over the tab, and closes when its page closes it")
    func popup() async throws {
        let (tab, webView, _) = try await openTab()
        try await run("window.signIn = window.open('about:blank')", in: webView)
        await waitUntil("the window opens") { tab.popup != nil }
        try await run("window.signIn.close()", in: webView)
        await waitUntil("the window closes") { tab.popup == nil }
    }

    @Test("An alert from the page waits for the owner")
    func alert() async throws {
        let (tab, webView, _) = try await openTab()
        let result = Task { try await webView.evaluateJavaScript("alert('Saved'); 'after'") as? String }
        await waitUntil("the alert shows") { tab.dialog != nil }
        let dialog = try #require(tab.dialog)
        #expect(dialog.kind == .alert)
        #expect(dialog.message == "Saved")
        #expect(dialog.host == "chat.example.com")
        dialog.answer(true)
        #expect(try await result.value == "after")
        #expect(tab.dialog == nil)
    }

    @Test("A question from the page gets the owner's answer", arguments: [true, false])
    func confirm(answer: Bool) async throws {
        let (tab, webView, _) = try await openTab()
        let result = Task {
            try await webView.evaluateJavaScript("confirm('Delete this chat?') ? 'yes' : 'no'") as? String
        }
        await waitUntil("the question shows") { tab.dialog != nil }
        tab.dialog?.answer(answer)
        #expect(try await result.value == (answer ? "yes" : "no"))
    }

    @Test("When the page changes its own address, the tab notes it at once")
    func addressWithinThePage() async throws {
        let log = SignInLog(.memory(SignInRecord()))
        let (tab, webView, _) = try await openTab(log: log)
        try await run("history.pushState({}, '', '/login')", in: webView)
        await waitUntil("the sign-in page shows") { tab.page?.kind == .signIn }
        try await run("history.pushState({}, '', '/c/1')", in: webView)
        await waitUntil("the site's page shows") { tab.page?.kind == .site }
        #expect(log.record.events.map(\.kind) == [.used, .signInNeeded, .signedIn])
    }
}
