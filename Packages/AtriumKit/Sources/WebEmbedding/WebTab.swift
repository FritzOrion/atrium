import Core
import EmbeddedSites
import Foundation
import Observation
import WebKit

/// One website in a tab, such as ChatGPT, signed in with the owner's own account.
///
/// Atrium shows the site and never reads, scripts or types into its pages (CLAUDE.md, "Web views"). The tab:
/// - keeps the site's sign-in in a store of its own (`WebsiteData`);
/// - decides where each navigation goes, from the site's description (`EmbeddedSite.decide`);
/// - notes the kind of page it shows in the sign-in log, for spike C1;
/// - tells its view what the owner needs to know: another website's address, a page that couldn't load, a
///   sign-in Google refuses, a download, a dialog from the page, or a sign-in window.
///
/// Its web view is made by `start()`, the first time the tab is shown, so making a tab has no side effects.
@Observable
@MainActor
public final class WebTab: NSObject {
    /// Something that stops the page from showing. It clears when a page loads.
    public enum Problem: Equatable, Sendable {
        /// The page couldn't load, with the system's reason, such as being offline.
        case couldNotLoad(String)
        /// The page stopped working twice in a short time, so the tab waits for the owner to reload it.
        case stoppedWorking
    }

    /// Something the owner asked for that the tab can't do, which it explains.
    public enum Refusal: Identifiable, Equatable, Sendable {
        /// Google refuses to sign anyone in inside an app.
        case googleSignIn
        /// The tab can't save files yet.
        case download

        public var id: Self { self }
    }

    public let site: EmbeddedSite

    /// The page showing, once one has loaded: what kind it is, and its address when it's another website's.
    public private(set) var page: Page?
    public private(set) var canGoBack = false
    public private(set) var canGoForward = false
    public private(set) var isLoading = false
    public private(set) var problem: Problem?
    /// Set when the owner tried something the tab can't do. The view explains it, then clears it.
    public var refusal: Refusal?
    /// An alert or question from a page, waiting for the owner's answer.
    public private(set) var dialog: WebDialog?
    /// A sign-in window a page opened, shown over the tab.
    public private(set) var popup: WebPopup?
    /// The tab's web view, once `start()` has made it.
    public private(set) var webView: WKWebView?

    @ObservationIgnored private let log: SignInLog
    @ObservationIgnored private let openOutside: @MainActor (URL) -> Void
    /// The store tests use instead of the site's own, so they leave nothing on disk.
    @ObservationIgnored private let storeForTests: WKWebsiteDataStore?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// When the page last stopped working, to tell a one-off from a page that keeps failing.
    @ObservationIgnored private var lastStop: Date?

    /// How soon a second stop after a reload counts as a page that keeps failing.
    static let repeatedStopInterval: TimeInterval = 60

    /// - Parameters:
    ///   - site: The website to show.
    ///   - log: Where the tab notes the kind of page it shows.
    ///   - openOutside: Opens a link in the owner's browser or mail app. Tests pass their own.
    public convenience init(
        site: EmbeddedSite,
        log: SignInLog,
        openOutside: @escaping @MainActor (URL) -> Void = WebTab.openInDefaultApp
    ) {
        self.init(site: site, log: log, openOutside: openOutside, store: nil)
    }

    init(
        site: EmbeddedSite,
        log: SignInLog,
        openOutside: @escaping @MainActor (URL) -> Void,
        store: WKWebsiteDataStore?
    ) {
        self.site = site
        self.log = log
        self.openOutside = openOutside
        self.storeForTests = store
    }

    /// Where the tab keeps the site's cookies and other data, its sign-in among them.
    private var store: WKWebsiteDataStore {
        storeForTests ?? WebsiteData.store(for: site)
    }

    /// Makes the web view and opens the site's home page. Only the first call does anything.
    public func start() {
        start { [site] webView in webView.load(URLRequest(url: site.home)) }
    }

    /// Makes the web view and loads its first page with `load`. Tests load a page of their own.
    func start(loading load: (WKWebView) -> Void) {
        guard webView == nil else { return }
        WebsiteData.keepOutOfBackups()
        log.loadIfNeeded()
        let webView = WKWebView(frame: .zero, configuration: WebsiteData.configuration(store: store))
        prepare(webView)
        observe(webView)
        self.webView = webView
        load(webView)
    }

    // MARK: The owner's actions

    public func goBack() {
        webView?.goBack()
    }

    public func goForward() {
        webView?.goForward()
    }

    /// Reloads the page, or opens the home page again when none has loaded.
    public func reload() {
        problem = nil
        guard let webView else { return }
        if webView.url == nil || page == nil {
            webView.load(URLRequest(url: site.home))
        } else {
            webView.reload()
        }
    }

    /// The address "Open in browser" opens: the page showing, or the home page when it isn't a web page.
    public var browserURL: URL {
        guard page != nil, let url = webView?.url else { return site.home }
        return url
    }

    /// Opens the page showing in the owner's browser.
    public func openInBrowser() {
        openOutside(browserURL)
    }

    /// Deletes the site's saved sign-in and everything else it keeps in Atrium, forgets the site's sign-in record,
    /// and opens the home page again, signed out.
    public func forgetSignIn() async {
        closePopup()
        await WebsiteData.removeAll(from: store)
        log.forget(site: site.id)
        Log.web.notice("Forgot the sign-in for \(self.site.id, privacy: .public)")
        webView?.load(URLRequest(url: site.home))
    }

    /// Closes the sign-in window, if one is open.
    public func closePopup() {
        guard let popup else { return }
        popup.webView.stopLoading()
        popup.webView.navigationDelegate = nil
        popup.webView.uiDelegate = nil
        self.popup = nil
    }

    // MARK: Web views

    /// Sets up a web view the tab shows, its own or a sign-in window's.
    private func prepare(_ webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        #if os(iOS)
        // The canvas shows until the page draws, instead of a white flash.
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        #endif
    }

    private func observe(_ webView: WKWebView) {
        // WebKit reports these changes on the main thread.
        observations = [
            webView.observe(\.url) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.addressChanged(in: webView) }
            },
            webView.observe(\.isLoading) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isLoading = webView.isLoading }
            },
            webView.observe(\.canGoBack) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoBack = webView.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoForward = webView.canGoForward }
            },
        ]
    }

    /// The address changed. While a page loads, its address is the one being asked for, which may be only a
    /// step in a chain of redirects, so the tab waits until the page is in (`didCommit`). Once loaded, a change
    /// is the page moving within itself, as chat sites do, and shows at once.
    private func addressChanged(in webView: WKWebView) {
        guard !webView.isLoading else { return }
        showPage(at: webView.url)
    }

    /// Shows the page at `url`, which the tab's web view has committed to, and notes its kind.
    func showPage(at url: URL?) {
        guard let url else { return }
        page = site.page(at: url)
        if let page {
            log.note(page.kind, site: site.id)
        }
    }

    /// Notes that a page has come in, which clears any problem.
    func pageCommitted(at url: URL?) {
        problem = nil
        showPage(at: url)
    }

    /// A page couldn't load. The web view goes back to its last page, whose address arrives through
    /// `addressChanged(in:)`.
    func loadFailed(_ error: any Error) {
        if Self.isExpected(error) { return }
        let error = error as NSError
        Log.web.error(
            "\(self.site.id, privacy: .public) couldn't load: \(error.domain, privacy: .public) \(error.code, privacy: .public)"
        )
        problem = .couldNotLoad(error.localizedDescription)
    }

    /// The page stopped working, as when the system ends its process to free memory. The tab reloads it once;
    /// if it stops again soon after, it waits for the owner.
    func pageStopped(at date: Date = .now) {
        defer { lastStop = date }
        if let lastStop, date.timeIntervalSince(lastStop) < Self.repeatedStopInterval {
            Log.web.error("\(self.site.id, privacy: .public) stopped working again")
            problem = .stoppedWorking
        } else {
            Log.web.notice("\(self.site.id, privacy: .public) stopped working; reloading")
            reload()
        }
    }

    /// Errors that are part of normal browsing: a load the tab cancelled, or one another load replaced.
    static func isExpected(_ error: any Error) -> Bool {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSURLErrorDomain, NSURLErrorCancelled):
            return true
        // WebKit's "Frame load interrupted" (102), after the tab cancels a load, such as a link it opened in
        // the browser, and "Plug-in handled load" (204).
        case ("WebKitErrorDomain", 102), ("WebKitErrorDomain", 204):
            return true
        default:
            return false
        }
    }

    // MARK: What the tab tells the owner

    /// Shows a dialog from a page. A page waits for its answer, so a second dialog while one is showing is
    /// answered with Cancel at once.
    func present(_ kind: WebDialog.Kind, message: String, host: String?, reply: @escaping @MainActor (Bool) -> Void) {
        guard dialog == nil else {
            reply(false)
            return
        }
        dialog = WebDialog(kind: kind, message: message, host: host) { [weak self] answer in
            reply(answer)
            self?.dialog = nil
        }
    }

    func refuse(_ refusal: Refusal) {
        Log.web.notice("\(self.site.id, privacy: .public) refused: \(String(describing: refusal), privacy: .public)")
        self.refusal = refusal
    }

    func open(outside url: URL) {
        openOutside(url)
    }

    /// Opens a sign-in window over the tab, made by WebKit with the configuration it gave.
    func openPopup(with configuration: WKWebViewConfiguration) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: configuration)
        prepare(webView)
        popup = WebPopup(webView: webView)
        return webView
    }

    /// Opens a link in the owner's browser, or for a `mailto:` link their mail app. The tab only ever asks
    /// it to open web and mail addresses (`EmbeddedSite.decide`).
    public static func openInDefaultApp(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}
