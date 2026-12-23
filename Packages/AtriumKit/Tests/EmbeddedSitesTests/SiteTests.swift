import Foundation
import Testing

@testable import EmbeddedSites

@Suite("Embedded sites")
struct SiteTests {
    @Test("Hosts are normalized: lowercase, without a trailing dot")
    func normalizedDescription() {
        #expect(site.domains == ["example.com"])
        #expect(site.signInPages.map(\.host) == ["auth.example.net", "chat.example.com"])
        #expect(site.signInPages[1].pathPrefixes == ["/login", "/magic-link"])
        #expect(site.home == url("https://chat.example.com/"))
        #expect(site.dataStoreID == UUID(uuidString: "00000000-0000-4000-8000-000000000001"))
    }

    @Test(
        "A site owns its domains and their subdomains, and nothing else",
        arguments: [
            ("example.com", true), ("chat.example.com", true), ("a.b.example.com", true), ("EXAMPLE.COM.", true),
            ("notexample.com", false), ("example.com.evil.net", false), ("example.net", false), ("com", false),
            ("", false),
        ]
    )
    func ownership(host: String, owned: Bool) {
        #expect(site.owns(host: host) == owned)
    }

    @Test(
        "Path prefixes match whole segments, in any case",
        arguments: [
            ("/login", true), ("/login/", true), ("/login/email", true), ("/LOGIN", true), ("/magic-link", true),
            ("/logins", false), ("/", false), ("", false), ("/chat/login", false),
        ]
    )
    func pathPrefixes(path: String, matches: Bool) {
        #expect(site.signInPages[1].matches(host: "chat.example.com", path: path) == matches)
    }

    @Test("A match with no prefixes covers every page on its host, and only that host")
    func wholeHost() {
        let match = site.signInPages[0]
        #expect(match.matches(host: "auth.example.net", path: "/"))
        #expect(match.matches(host: "Auth.Example.Net.", path: "/u/login/identifier"))
        #expect(!match.matches(host: "www.auth.example.net", path: "/"))
    }

    @Test(
        "Pages are the site's own, sign-in pages or elsewhere",
        arguments: [
            ("https://chat.example.com/c/1234", Page.Kind.site, nil as String?),
            ("https://chat.example.com/", .site, nil),
            ("https://help.example.com/article", .site, nil),
            ("https://chat.example.com/login", .signIn, nil),
            ("https://chat.example.com/magic-link#token", .signIn, nil),
            ("https://auth.example.net/u/login", .signIn, "auth.example.net"),
            ("https://appleid.apple.com/auth/authorize", .signIn, "appleid.apple.com"),
            ("https://login.microsoftonline.com/common", .signIn, "login.microsoftonline.com"),
            ("https://accounts.google.com/o/oauth2", .signIn, "accounts.google.com"),
            ("https://news.example.org/story", .elsewhere, "news.example.org"),
            ("http://chat.example.com/", .site, nil),
        ]
    )
    func pageKinds(address: String, kind: Page.Kind, foreignHost: String?) throws {
        let page = try #require(site.page(at: url(address)))
        #expect(page.kind == kind)
        #expect(page.foreignHost == foreignHost)
    }

    @Test(
        "Addresses that aren't web pages aren't pages",
        arguments: ["about:blank", "blob:https://chat.example.com/1", "data:text/plain,hi", "mailto:a@example.com"]
    )
    func notPages(address: String) {
        #expect(site.page(at: url(address)) == nil)
    }

    @Test("Sign-in providers are found by host, and only Google refuses apps")
    func providers() {
        #expect(SignInProvider.provider(of: "appleid.apple.com") == .apple)
        #expect(SignInProvider.provider(of: "AppleID.Apple.com.") == .apple)
        #expect(SignInProvider.provider(of: "accounts.google.com") == .google)
        #expect(SignInProvider.provider(of: "login.live.com") == .microsoft)
        #expect(SignInProvider.provider(of: "apple.com") == nil)
        #expect(SignInProvider.provider(of: "google.com") == nil)
        #expect(SignInProvider.allCases.filter { !$0.worksInsideApps } == [.google])
    }

    @Test(
        "Only the site's own secure pages may use the microphone, and nothing may use the camera",
        arguments: [
            (MediaRequest.microphone, "https", "chat.example.com", true),
            (.microphone, "HTTPS", "example.com", true),
            (.camera, "https", "chat.example.com", false),
            (.cameraAndMicrophone, "https", "chat.example.com", false),
            (.microphone, "http", "chat.example.com", false),
            (.microphone, "https", "auth.example.net", false),
            (.microphone, "https", "appleid.apple.com", false),
            (.camera, "https", "tracker.example.org", false),
        ]
    )
    func media(request: MediaRequest, scheme: String, host: String, allowed: Bool) {
        #expect(site.allowsCapture(request, scheme: scheme, host: host) == allowed)
    }
}
