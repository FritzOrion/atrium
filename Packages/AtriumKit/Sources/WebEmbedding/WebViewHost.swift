import SwiftUI
import WebKit

/// Shows a web view that a `WebTab` owns, such as the tab's own or a sign-in window's.
///
/// The web view outlives this view: when it goes, as when the owner switches tabs, the page stays as it was
/// and comes back with the view. Until there's a web view, it shows nothing.
public struct WebViewHost {
    private let webView: WKWebView?

    public init(_ webView: WKWebView?) {
        self.webView = webView
    }
}

#if os(macOS)
extension WebViewHost: NSViewRepresentable {
    public func makeNSView(context: Context) -> WebViewContainer {
        WebViewContainer()
    }

    public func updateNSView(_ container: WebViewContainer, context: Context) {
        container.show(webView)
    }

    public static func dismantleNSView(_ container: WebViewContainer, coordinator: ()) {
        container.show(nil)
    }
}
#else
extension WebViewHost: UIViewRepresentable {
    public func makeUIView(context: Context) -> WebViewContainer {
        WebViewContainer()
    }

    public func updateUIView(_ container: WebViewContainer, context: Context) {
        container.show(webView)
    }

    public static func dismantleUIView(_ container: WebViewContainer, coordinator: ()) {
        container.show(nil)
    }
}
#endif

#if os(macOS)
/// A plain view that holds a web view, filling it, so the web view can move between containers.
public final class WebViewContainer: NSView {
    private weak var webView: WKWebView?
}
#else
/// A plain view that holds a web view, filling it, so the web view can move between containers.
public final class WebViewContainer: UIView {
    private weak var webView: WKWebView?
}
#endif

extension WebViewContainer {
    func show(_ webView: WKWebView?) {
        guard webView !== self.webView else { return }
        // Another container may have taken the old web view already; it's only ours to remove if it's here.
        if let old = self.webView, old.superview === self {
            old.removeFromSuperview()
        }
        self.webView = webView
        guard let webView else { return }
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}
