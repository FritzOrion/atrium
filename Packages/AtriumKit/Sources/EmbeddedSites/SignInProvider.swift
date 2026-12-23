/// A company whose account can sign the owner in to a site, such as "Continue with Apple".
public enum SignInProvider: String, CaseIterable, Sendable {
    case apple
    case google
    case microsoft

    /// The hosts of the provider's sign-in pages.
    public var hosts: [String] {
        switch self {
        case .apple: ["appleid.apple.com"]
        case .google: ["accounts.google.com"]
        case .microsoft: ["login.live.com", "login.microsoftonline.com"]
        }
    }

    /// Whether signing in with this provider works inside an app's web view.
    ///
    /// Google refuses it (`disallowed_useragent`, since 2021) and asks apps to use the system browser, whose
    /// sign-in an embedded tab can't share. So Atrium says so instead of showing Google's error page.
    public var worksInsideApps: Bool { self != .google }

    /// The provider whose sign-in page is on `host`, if any.
    public static func provider(of host: String) -> SignInProvider? {
        let host = WebHost.normalized(host)
        return allCases.first { $0.hosts.contains(host) }
    }
}
