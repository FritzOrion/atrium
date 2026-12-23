import Foundation

/// Something a tab was asked to open, by the owner or by the page.
public struct NavigationRequest: Hashable, Sendable {
    /// Where it opens.
    public enum Target: Hashable, Sendable {
        /// The tab's page itself.
        case page
        /// A frame inside the page.
        case frame
        /// A new window: a link with `target="_blank"`, or the page's own `window.open`.
        case newWindow
    }

    public var url: URL
    public var target: Target
    /// Whether the owner clicked a link. Redirects, forms and the page's own scripts aren't clicks.
    public var isLinkClick: Bool
    /// Whether it's a download: a link marked for download, or a file the tab can't show.
    public var isDownload: Bool

    public init(url: URL, target: Target, isLinkClick: Bool = false, isDownload: Bool = false) {
        self.url = url
        self.target = target
        self.isLinkClick = isLinkClick
        self.isDownload = isDownload
    }

    /// The address of an empty page. A new window a page opens without an address starts with it.
    public static let blankPage: URL = {
        guard let url = URL(string: "about:blank") else { preconditionFailure("about:blank must parse") }
        return url
    }()
}

/// What a tab does with a `NavigationRequest`.
public enum NavigationDecision: Hashable, Sendable {
    /// Load it where it was asked for.
    case load
    /// Load it in a window over the tab. Sign in with Apple and similar sign-ins open one.
    case loadInPopup
    /// Open it in the owner's browser, or for a `mailto:` link their mail app.
    case openOutside(URL)
    /// Don't load it, and say why: Google refuses sign-in inside apps (`SignInProvider.worksInsideApps`).
    case refuseGoogleSignIn
    /// Don't load it, and say why: the tab can't save downloads yet.
    case refuseDownload
    /// Do nothing.
    case ignore
}

extension EmbeddedSite {
    /// Decides what a tab does with a request.
    ///
    /// - The site's own pages, its sign-in pages and Apple's or Microsoft's sign-in pages stay in the tab.
    /// - A link the owner clicks to any other website opens in their browser, as does a new window for one.
    /// - Redirects and the page's own navigations load in the tab, wherever they lead, because signing in
    ///   passes through several sites. When the tab leaves the site, it shows the other site's address.
    /// - Frames always load: they belong to the page, such as a check that the visitor is human.
    /// - Downloads are refused, and so is content the page made itself opening as a page or window.
    /// - Links to other apps do nothing, except `mailto:` links the owner clicks.
    public func decide(_ request: NavigationRequest) -> NavigationDecision {
        if request.isDownload { return .refuseDownload }
        let url = request.url
        switch url.scheme?.lowercased() {
        case "http", "https":
            return decideWebPage(request)
        case "about":
            // An empty page: what a frame or a new sign-in window starts with.
            switch request.target {
            case .page, .frame: return .load
            case .newWindow: return .loadInPopup
            }
        case "blob", "data":
            // Content the page made itself. A frame may show it. As a whole page or window it's a file, such as
            // one the owner asked to save, so the tab says it can't save files yet.
            return request.target == .frame ? .load : .refuseDownload
        case "mailto":
            return request.isLinkClick || request.target == .newWindow ? .openOutside(url) : .ignore
        default:
            return .ignore
        }
    }

    private func decideWebPage(_ request: NavigationRequest) -> NavigationDecision {
        guard let host = WebHost.of(request.url) else { return .ignore }
        if request.target == .frame { return .load }
        if SignInProvider.provider(of: host)?.worksInsideApps == false { return .refuseGoogleSignIn }
        let staysInTab = keepsInTab(host: host)
        switch request.target {
        case .newWindow:
            return staysInTab ? .loadInPopup : .openOutside(request.url)
        case .page, .frame:
            return request.isLinkClick && !staysInTab ? .openOutside(request.url) : .load
        }
    }

    /// Whether a response is a file to download rather than a page to show: the tab can't show its type, or
    /// the server marks it as an attachment.
    public static func isDownload(canShowType: Bool, contentDisposition: String?) -> Bool {
        guard canShowType else { return true }
        let disposition = contentDisposition?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return disposition == "attachment" || disposition.hasPrefix("attachment;")
    }
}
