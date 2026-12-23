import Foundation
import Testing

@testable import EmbeddedSites

@Suite("Where a tab's navigations go")
struct NavigationTests {
    private func decide(
        _ address: String,
        _ target: NavigationRequest.Target,
        click: Bool = false,
        download: Bool = false
    ) -> NavigationDecision {
        site.decide(NavigationRequest(url: url(address), target: target, isLinkClick: click, isDownload: download))
    }

    @Test(
        "The site's pages, its sign-in pages and working providers stay in the tab, even when clicked",
        arguments: [
            "https://chat.example.com/c/1", "https://help.example.com/", "https://auth.example.net/u/login",
            "https://appleid.apple.com/auth/authorize", "https://login.live.com/oauth20", "http://chat.example.com/",
        ]
    )
    func staysInTab(address: String) {
        #expect(decide(address, .page, click: true) == .load)
        #expect(decide(address, .page) == .load)
    }

    @Test("A link the owner clicks to another website opens in their browser")
    func clickedLinkLeaves() {
        let address = "https://news.example.org/story?id=1"
        #expect(decide(address, .page, click: true) == .openOutside(url(address)))
    }

    @Test("Redirects and the page's own navigations load anywhere, because signing in passes through other sites")
    func redirectsLoad() {
        #expect(decide("https://news.example.org/story", .page) == .load)
        #expect(decide("https://sso.example.org/continue", .page) == .load)
    }

    @Test("Google's sign-in is refused, clicked or not, in the page or a new window")
    func googleRefused() {
        let google = "https://accounts.google.com/o/oauth2/v2/auth?client_id=x"
        #expect(decide(google, .page) == .refuseGoogleSignIn)
        #expect(decide(google, .page, click: true) == .refuseGoogleSignIn)
        #expect(decide(google, .newWindow) == .refuseGoogleSignIn)
        #expect(decide("https://ACCOUNTS.google.com./signin", .page) == .refuseGoogleSignIn)
    }

    @Test(
        "Frames always load, whatever their address, Google's sign-in button included",
        arguments: [
            "https://chat.example.com/frame", "https://challenge.example.org/check",
            "https://accounts.google.com/gsi/button", "about:blank", "blob:https://chat.example.com/1",
            "data:text/html,hi",
        ]
    )
    func framesLoad(address: String) {
        #expect(decide(address, .frame) == .load)
        #expect(decide(address, .frame, click: true) == .load)
    }

    @Test("New windows: sign-in windows open over the tab, other websites in the browser")
    func newWindows() {
        #expect(decide("https://appleid.apple.com/auth/authorize", .newWindow) == .loadInPopup)
        #expect(decide("https://chat.example.com/share/1", .newWindow, click: true) == .loadInPopup)
        #expect(decide("https://auth.example.net/popup", .newWindow) == .loadInPopup)
        #expect(decide("about:blank", .newWindow) == .loadInPopup)
        let other = "https://docs.example.org/guide"
        #expect(decide(other, .newWindow, click: true) == .openOutside(url(other)))
        #expect(decide(other, .newWindow) == .openOutside(url(other)))
    }

    @Test("Downloads are refused wherever they're asked for")
    func downloads() {
        #expect(decide("https://chat.example.com/file.zip", .page, click: true, download: true) == .refuseDownload)
        #expect(decide("blob:https://chat.example.com/1", .page, download: true) == .refuseDownload)
        #expect(decide("https://files.example.org/a.pdf", .newWindow, download: true) == .refuseDownload)
        #expect(decide("https://chat.example.com/file", .frame, download: true) == .refuseDownload)
    }

    @Test("Content the page made itself shows in a frame; as a page or window it's a download, which is refused")
    func madeByThePage() {
        #expect(decide("blob:https://chat.example.com/1", .page) == .refuseDownload)
        #expect(decide("data:text/html,hi", .page, click: true) == .refuseDownload)
        #expect(decide("blob:https://chat.example.com/1", .newWindow) == .refuseDownload)
        #expect(decide("about:blank", .page) == .load)
    }

    @Test("Mail links the owner clicks open in their mail app; other apps' links do nothing")
    func otherApps() {
        #expect(decide("mailto:help@example.com", .page, click: true) == .openOutside(url("mailto:help@example.com")))
        #expect(decide("mailto:help@example.com", .newWindow) == .openOutside(url("mailto:help@example.com")))
        #expect(decide("mailto:help@example.com", .page) == .ignore)
        #expect(decide("tel:5550100", .page, click: true) == .ignore)
        #expect(decide("atrium://tasks", .page, click: true) == .ignore)
        #expect(decide("javascript:void(0)", .page, click: true) == .ignore)
        #expect(decide("file:///etc/hosts", .page, click: true) == .ignore)
        #expect(decide("https:/no-host", .page, click: true) == .ignore)
    }

    @Test(
        "A response is a download when the tab can't show it or it's an attachment",
        arguments: [
            (true, nil as String?, false), (true, "inline", false), (true, "attachment", true),
            (true, "Attachment; filename=\"a.pdf\"", true), (true, "  attachment ", true),
            (true, "attachments", false), (false, nil, true), (false, "inline", true),
        ]
    )
    func downloadResponses(canShow: Bool, disposition: String?, isDownload: Bool) {
        #expect(EmbeddedSite.isDownload(canShowType: canShow, contentDisposition: disposition) == isDownload)
    }
}
