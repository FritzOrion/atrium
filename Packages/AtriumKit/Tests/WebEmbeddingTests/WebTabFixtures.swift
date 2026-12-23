import EmbeddedSites
import Foundation
import Testing
import WebKit

@testable import WebEmbedding

/// A made-up site: chat on `chat.example.com`, signing in on `auth.example.net` or `chat.example.com/login`.
/// Tests load its pages from strings, so nothing goes to the network.
let site = EmbeddedSite(
    id: "example",
    name: "Example Chat",
    home: "https://chat.example.com/",
    domains: ["example.com"],
    signInPages: [
        PageMatch(host: "auth.example.net"),
        PageMatch(host: "chat.example.com", pathPrefixes: ["/login"]),
    ],
    dataStoreID: "00000000-0000-4000-8000-000000000002"
)

func url(_ string: String) -> URL {
    URL(string: string)!
}

/// The links a tab opened outside Atrium.
@MainActor
final class OpenedLinks {
    var urls: [URL] = []
}

/// A tab on the made-up site, with a sign-in log in memory and a store that keeps nothing on disk.
@MainActor
func makeTab(log: SignInLog = SignInLog(.memory(SignInRecord()))) -> (tab: WebTab, opened: OpenedLinks) {
    let opened = OpenedLinks()
    let tab = WebTab(site: site, log: log, openOutside: { opened.urls.append($0) }, store: .nonPersistent())
    return (tab, opened)
}

/// Waits until `condition` holds. After ten seconds it records an issue instead of waiting forever.
@MainActor
func waitUntil(
    _ description: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () -> Bool
) async {
    let deadline = ContinuousClock.now + .seconds(10)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("Timed out waiting until \(description)", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(20))
    }
}
