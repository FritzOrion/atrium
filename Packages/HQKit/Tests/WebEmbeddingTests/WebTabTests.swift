import EmbeddedSites
import Foundation
import Testing
import WebKit

@testable import WebEmbedding

@MainActor
@Suite("A web tab")
struct WebTabTests {
    @Test("The site's own pages show no address; another website's page shows its host")
    func pages() {
        let (tab, _) = makeTab()
        tab.showPage(at: url("https://chat.example.com/c/1"))
        #expect(tab.page == Page(kind: .site, foreignHost: nil))
        tab.showPage(at: url("https://auth.example.net/u/login"))
        #expect(tab.page == Page(kind: .signIn, foreignHost: "auth.example.net"))
        tab.showPage(at: url("https://elsewhere.example.org/"))
        #expect(tab.page == Page(kind: .elsewhere, foreignHost: "elsewhere.example.org"))
        // An empty page isn't a web page.
        tab.showPage(at: url("about:blank"))
        #expect(tab.page == nil)
    }

    @Test("Each page is noted in the sign-in log")
    func noted() {
        let log = SignInLog(.memory(SignInRecord()))
        let (tab, _) = makeTab(log: log)
        tab.showPage(at: url("https://chat.example.com/login"))
        tab.showPage(at: url("https://chat.example.com/c/1"))
        tab.showPage(at: url("https://elsewhere.example.org/"))
        #expect(log.record.events.map(\.kind) == [.signInNeeded, .signedIn, .used])
        #expect(log.record.events.allSatisfy { $0.site == "example" })
    }

    @Test("A page that couldn't load is a problem until a page loads")
    func couldNotLoad() {
        let (tab, _) = makeTab()
        let offline = URLError(.notConnectedToInternet)
        tab.loadFailed(offline)
        #expect(tab.problem == .couldNotLoad(offline.localizedDescription))
        tab.pageCommitted(at: url("https://chat.example.com/"))
        #expect(tab.problem == nil)
    }

    @Test(
        "Loads that the tab cancelled, or that another replaced, aren't problems",
        arguments: [
            NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled),
            NSError(domain: "WebKitErrorDomain", code: 102),
            NSError(domain: "WebKitErrorDomain", code: 204),
        ]
    )
    func expectedFailures(error: NSError) {
        let (tab, _) = makeTab()
        tab.loadFailed(error)
        #expect(tab.problem == nil)
    }

    @Test("A page that stops working reloads; if it stops again within a minute, the tab waits for the owner")
    func stopped() {
        let (tab, _) = makeTab()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        tab.pageStopped(at: start)
        #expect(tab.problem == nil)
        tab.pageStopped(at: start.addingTimeInterval(30))
        #expect(tab.problem == .stoppedWorking)
        tab.reload()
        #expect(tab.problem == nil)
        // More than a minute after the last stop, it's a one-off again.
        tab.pageStopped(at: start.addingTimeInterval(91))
        #expect(tab.problem == nil)
    }

    @Test("A dialog waits for the owner; a second one while it shows is cancelled at once")
    func dialogs() throws {
        let (tab, _) = makeTab()
        var answers: [String: Bool] = [:]
        tab.present(.confirm, message: "Delete this chat?", host: "chat.example.com") { answers["first"] = $0 }
        tab.present(.alert, message: "Saved", host: "chat.example.com") { answers["second"] = $0 }
        #expect(answers == ["second": false])

        let dialog = try #require(tab.dialog)
        #expect(dialog.kind == .confirm)
        #expect(dialog.message == "Delete this chat?")
        #expect(dialog.host == "chat.example.com")
        dialog.answer(true)
        #expect(answers == ["first": true, "second": false])
        #expect(tab.dialog == nil)
    }

    @Test("Only a dialog's first answer counts, and one that goes away unanswered answers Cancel")
    func dialogAnswers() {
        var answers: [Bool] = []
        let dialog = WebDialog(kind: .confirm, message: "Leave?", host: nil) { answers.append($0) }
        dialog.answer(true)
        dialog.answer(false)
        #expect(answers == [true])

        var unanswered: WebDialog? = WebDialog(kind: .alert, message: "Hi", host: nil) { answers.append($0) }
        #expect(unanswered?.message == "Hi")
        unanswered = nil
        #expect(answers == [true, false])
    }

    @Test("Open in browser opens the home page until a web page shows")
    func browser() {
        let (tab, opened) = makeTab()
        #expect(tab.browserURL == site.home)
        tab.openInBrowser()
        #expect(opened.urls == [site.home])
    }

    @Test("Refusals wait for the view to explain them")
    func refusals() {
        let (tab, _) = makeTab()
        tab.refuse(.googleSignIn)
        #expect(tab.refusal == .googleSignIn)
        tab.refusal = nil
        tab.refuse(.download)
        #expect(tab.refusal == .download)
    }

    @Test("Forgetting the sign-in forgets the site's record and keeps other sites'")
    func forget() async {
        let log = SignInLog(.memory(SignInRecord()))
        log.note(.site, site: "example")
        log.note(.site, site: "other")
        let (tab, _) = makeTab(log: log)
        await tab.forgetSignIn()
        #expect(log.record.events.map(\.site) == ["other"])
    }
}

#if os(iOS)
@MainActor
@Suite("Saved sign-ins on iPhone and iPad")
struct WebsiteDataBackupTests {
    @Test("WebKit's folder, where the tabs keep their sign-ins, stays out of device backups")
    func excludedFromBackups() throws {
        WebsiteData.keepOutOfBackups()
        let values = try WebsiteData.folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }
}
#endif
