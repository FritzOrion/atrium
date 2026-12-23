import Foundation

/// A website Atrium shows in a tab of its own, such as ChatGPT, signed in with the owner's own account.
///
/// Atrium only shows the site. It never reads, scripts or types into its pages, which the sites' terms forbid
/// (CLAUDE.md, "Web views"). Everything Atrium knows about a site is in this description: where the tab starts,
/// which pages are the site's own, and which ones ask the owner to sign in.
public struct EmbeddedSite: Hashable, Sendable, Identifiable {
    /// A short, stable name, such as "chatgpt". The sign-in record keeps it, so it never changes.
    public let id: String
    /// The name the owner sees, such as "ChatGPT".
    public let name: String
    /// The page the tab opens.
    public let home: URL
    /// The site's own domains, lowercased. Their pages, and their subdomains' pages, are the site's own.
    public let domains: [String]
    /// The site's own sign-in pages. Sign-in providers' pages, such as Apple's, are sign-in pages too.
    public let signInPages: [PageMatch]
    /// The tab's own store of cookies and website data, which holds the sign-in.
    ///
    /// Never change it: a tab with a new store starts signed out.
    public let dataStoreID: UUID

    /// `home` must be an https address and `dataStoreID` a UUID. Both are written in Atrium's code, so a mistake
    /// stops Atrium at once instead of leaving a tab that can't work.
    public init(
        id: String,
        name: String,
        home: String,
        domains: [String],
        signInPages: [PageMatch],
        dataStoreID: String
    ) {
        guard let home = URL(string: home), home.scheme == "https", WebHost.of(home) != nil else {
            preconditionFailure("\(id): the home page must be an https address")
        }
        guard let dataStoreID = UUID(uuidString: dataStoreID) else {
            preconditionFailure("\(id): the data store ID must be a UUID")
        }
        self.id = id
        self.name = name
        self.home = home
        self.domains = domains.map(WebHost.normalized)
        self.signInPages = signInPages
        self.dataStoreID = dataStoreID
    }

    /// Whether `host` is one of the site's own domains or their subdomains.
    public func owns(host: String) -> Bool {
        let host = WebHost.normalized(host)
        return domains.contains { WebHost.host(host, isWithin: $0) }
    }

    /// What kind of page `url` is, or `nil` for an address that isn't a web page, such as `about:blank`.
    public func page(at url: URL) -> Page? {
        guard let host = WebHost.of(url) else { return nil }
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        let isOwn = owns(host: host)
        let isSignIn =
            signInPages.contains { $0.matches(host: host, path: path) } || SignInProvider.provider(of: host) != nil
        let kind: Page.Kind = isSignIn ? .signIn : (isOwn ? .site : .elsewhere)
        return Page(kind: kind, foreignHost: isOwn ? nil : host)
    }

    /// Whether pages on `host` belong in the tab: the site's own, its sign-in pages, and the pages of sign-in
    /// providers that work inside apps.
    func keepsInTab(host: String) -> Bool {
        owns(host: host) || signInPages.contains { $0.host == host }
            || SignInProvider.provider(of: host)?.worksInsideApps == true
    }
}

/// A page a tab shows, as far as Atrium needs to know.
public struct Page: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// One of the site's own pages.
        case site
        /// A page that asks the owner to sign in: the site's own, or a provider's, such as Apple's.
        case signIn
        /// A page on another website.
        case elsewhere
    }

    public let kind: Kind
    /// The page's host when it isn't one of the site's own. The tab shows it, so the owner always knows
    /// whose page they're on.
    public let foreignHost: String?

    public init(kind: Kind, foreignHost: String?) {
        self.kind = kind
        self.foreignHost = foreignHost
    }
}

/// Pages on one host whose path starts with one of some prefixes, such as `claude.ai/login`.
public struct PageMatch: Hashable, Sendable {
    public let host: String
    /// Path prefixes such as "/login". Each matches whole path segments: "/login" matches "/login" and
    /// "/login/email", not "/logins". An empty list matches every page on the host.
    public let pathPrefixes: [String]

    public init(host: String, pathPrefixes: [String] = []) {
        self.host = WebHost.normalized(host)
        self.pathPrefixes = pathPrefixes.map { prefix in
            var prefix = prefix.lowercased()
            while prefix.hasSuffix("/") { prefix.removeLast() }
            return prefix
        }
    }

    func matches(host: String, path: String) -> Bool {
        guard WebHost.normalized(host) == self.host else { return false }
        if pathPrefixes.isEmpty { return true }
        let path = path.lowercased()
        return pathPrefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}

/// Hosts of web addresses, compared the way browsers compare them.
enum WebHost {
    /// The host of an http or https address, normalized, or `nil` for any other address.
    static func of(_ url: URL) -> String? {
        guard
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = components.host, !host.isEmpty
        else { return nil }
        return normalized(host)
    }

    /// Lowercased, without the trailing dot of a fully qualified name.
    static func normalized(_ host: String) -> String {
        var host = host.lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        return host
    }

    /// Whether `host` is `domain` or one of its subdomains. Both must be normalized.
    static func host(_ host: String, isWithin domain: String) -> Bool {
        !domain.isEmpty && (host == domain || host.hasSuffix("." + domain))
    }
}
