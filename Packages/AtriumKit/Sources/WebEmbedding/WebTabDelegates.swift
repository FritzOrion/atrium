import EmbeddedSites
import Foundation
import WebKit

#if os(macOS)
import AppKit
#endif

// The tab is the delegate of its own web view and of any sign-in window's. Every decision comes from the site's
// description, which EmbeddedSitesTests check; this file only connects it to WebKit.

extension WebTab: WKNavigationDelegate {
    public func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let request = NavigationRequest(action) else {
            decisionHandler(.cancel)
            return
        }
        switch site.decide(request) {
        case .load, .loadInPopup:
            // A new window that's allowed is opened next, by `webView(_:createWebViewWith:for:windowFeatures:)`.
            decisionHandler(.allow)
        case .openOutside(let url):
            open(outside: url)
            decisionHandler(.cancel)
        case .refuseGoogleSignIn:
            refuse(.googleSignIn)
            // A sign-in window that went to Google has nothing left to show.
            if webView === popup?.webView { closePopup() }
            decisionHandler(.cancel)
        case .refuseDownload:
            refuse(.download)
            decisionHandler(.cancel)
        case .ignore:
            decisionHandler(.cancel)
        }
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        guard EmbeddedSite.isDownload(canShowType: response.canShowMIMEType, contentDisposition: disposition) else {
            decisionHandler(.allow)
            return
        }
        // A frame's download is refused quietly: the owner didn't ask for it.
        if response.isForMainFrame { refuse(.download) }
        decisionHandler(.cancel)
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === self.webView {
            pageCommitted(at: webView.url)
        } else if let popup, webView === popup.webView {
            popup.page = webView.url.flatMap(site.page(at:))
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // The page may have changed its own address while it loaded.
        if webView === self.webView {
            showPage(at: webView.url)
        }
    }

    public func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        if webView === self.webView { loadFailed(error) }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if webView === self.webView { loadFailed(error) }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView {
            pageStopped()
        } else if webView === popup?.webView {
            closePopup()
        }
    }
}

extension WebTab: WKUIDelegate {
    /// A page asked for a new window. Sign-in windows open over the tab; links to other websites open in the
    /// owner's browser. A sign-in window can't open another: its page goes to the one already open.
    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let url = action.request.url ?? NavigationRequest.blankPage
        let request = NavigationRequest(
            url: url,
            target: .newWindow,
            isLinkClick: action.navigationType == .linkActivated,
            isDownload: action.shouldPerformDownload
        )
        switch site.decide(request) {
        case .loadInPopup:
            if let popup {
                popup.webView.load(action.request)
                return nil
            }
            return openPopup(with: configuration)
        case .openOutside(let url):
            open(outside: url)
        case .refuseGoogleSignIn:
            refuse(.googleSignIn)
        case .refuseDownload:
            refuse(.download)
        case .load, .ignore:
            break
        }
        return nil
    }

    public func webViewDidClose(_ webView: WKWebView) {
        if webView === popup?.webView { closePopup() }
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        present(.alert, message: message, host: Self.host(of: frame)) { _ in completionHandler() }
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        present(.confirm, message: message, host: Self.host(of: frame)) { answer in completionHandler(answer) }
    }

    /// Only the site's own secure pages in the tab itself may use the microphone, and nothing the camera
    /// (`EmbeddedSite.allowsCapture`). Both the page and the frame asking must qualify.
    public func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        let request: MediaRequest =
            switch type {
            case .microphone: .microphone
            case .camera: .camera
            case .cameraAndMicrophone: .cameraAndMicrophone
            @unknown default: .cameraAndMicrophone
            }
        let frameOrigin = frame.securityOrigin
        let allowed =
            webView === self.webView
            && site.allowsCapture(request, scheme: origin.protocol, host: origin.host)
            && site.allowsCapture(request, scheme: frameOrigin.protocol, host: frameOrigin.host)
        decisionHandler(allowed ? .grant : .deny)
    }

    #if os(macOS)
    /// Choosing files to attach. iPhone and iPad show the system's own picker without help.
    public func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        let finish: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
        if let window = webView.window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }
    #endif

    /// The host a dialog came from, so the owner knows who's asking.
    private static func host(of frame: WKFrameInfo) -> String? {
        let host = frame.securityOrigin.host
        return host.isEmpty ? nil : host
    }
}

extension NavigationRequest {
    /// The request a WebKit navigation makes, or `nil` when it has no address.
    @MainActor
    init?(_ action: WKNavigationAction) {
        guard let url = action.request.url else { return nil }
        let target: Target =
            if let frame = action.targetFrame {
                frame.isMainFrame ? .page : .frame
            } else {
                .newWindow
            }
        self.init(
            url: url,
            target: target,
            isLinkClick: action.navigationType == .linkActivated,
            isDownload: action.shouldPerformDownload
        )
    }
}
