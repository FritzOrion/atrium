import EmbeddedSites
import Observation
import WebKit

/// A window a page opened over its tab, such as Sign in with Apple's.
@Observable
@MainActor
public final class WebPopup: Identifiable {
    public let id = UUID()
    public let webView: WKWebView
    /// The page showing, once one has loaded.
    public internal(set) var page: Page?

    init(webView: WKWebView) {
        self.webView = webView
    }
}
